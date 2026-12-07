library(promises)


curl_fetch_async <- function(
  url,
  pool = NULL,
  data = NULL,
  handle = curl::new_handle()
) {
  p <- promises::promise(function(resolve, reject) {
    curl::curl_fetch_multi(
      url,
      done = resolve,
      fail = reject,
      pool = pool,
      data = data,
      handle = handle
    )
  })

  finished <- FALSE
  poll <- function() {
    if (!finished) {
      curl::multi_run(timeout = 0, poll = TRUE, pool = pool)
      later::later(poll, 0.01)
    }
  }
  poll()

  p %>%
    finally(function() {
      finished <<- TRUE
    })
}


# A way of sending an HTTP request using a socketConnection. This isn't as
# reliable as using curl, so we'll use it only when curl can't do what we want.
http_request_con_async <- function(request, host, port) {
  resolve_fun <- NULL
  reject_fun <- NULL
  con <- NULL

  p <- promises::promise(function(resolve, reject) {
    resolve_fun <<- resolve
    reject_fun <<- reject
    con <<- socketConnection(host, port)
    writeLines(c(request, ""), con)
  })

  result <- NULL
  # finished <- FALSE
  poll <- function() {
    result <<- readLines(con)
    if (length(result) > 0) {
      resolve_fun(result)
    } else {
      later::later(poll, 0.01)
    }
  }
  poll()

  p %>%
    finally(function() {
      close(con)
    })
}


wait_for_it <- function() {
  while (!later::loop_empty()) {
    later::run_now()
  }
}


# Block until the promise is resolved/rejected. If resolved, return the value.
# If rejected, throw (yes throw, not return) the error.
extract <- function(promise) {
  promise_value <- NULL
  error <- NULL
  promise %...>%
    (function(value) promise_value <<- value) %...!%
    (function(reason) error <<- reason)

  wait_for_it()
  if (!is.null(error)) {
    stop(error)
  } else {
    promise_value
  }
}


# Make an HTTP request using curl.
fetch <- function(url, handle = curl::new_handle(), gzip = TRUE) {
  if (!gzip) {
    # Disable gzip; this is often needed only because the unit tests predate
    # gzip support in httpuv
    curl::handle_setopt(handle, accept_encoding = NULL)
  }

  p <- curl_fetch_async(url, handle = handle)
  extract(p)
}

# Make an HTTP request using a socketConnection. Not as robust as fetch(), so
# we'll use this only when necessary.
http_request_con <- function(request, host, port) {
  p <- http_request_con_async(request, host, port)
  extract(p)
}


local_url <- function(path, port) {
  stopifnot(grepl("^/", path))
  paste0("http://127.0.0.1:", port, path)
}

parse_http_date <- function(x) {
  strptime(x, format = "%a, %d %b %Y %H:%M:%S GMT", tz = "GMT")
}

raw_file_content <- function(filename) {
  size <- file.info(filename)$size
  readBin(filename, "raw", n = size)
}

# Given a POSIXct object, return a date string in the format required for a
# HTTP Date header. For example: "Wed, 21 Oct 2015 07:28:00 GMT"
http_date_string <- function(time) {
  weekday_names <- c("Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat")
  weekday_num <- as.integer(strftime(time, format = "%w", tz = "GMT"))
  weekday_name <- weekday_names[weekday_num + 1]

  month_names <- c(
    "Jan",
    "Feb",
    "Mar",
    "Apr",
    "May",
    "Jun",
    "Jul",
    "Aug",
    "Sep",
    "Oct",
    "Nov",
    "Dec"
  )
  month_num <- as.integer(strftime(time, format = "%m", tz = "GMT"))
  month_name <- month_names[month_num]

  strftime(
    time,
    paste0(weekday_name, ", %d ", month_name, " %Y %H:%M:%S GMT"),
    tz = "GMT"
  )
}

# Sends one or more raw HTTP requests in turn over a single blocking,
# keep-alive TCP connection, and reads back exactly as many bytes as each
# response's Content-Length header promises. Unlike curl-based fetch(), which
# stops reading at Content-Length regardless of how many bytes the server
# actually wrote, this lets tests notice a server that sends a body longer
# (or shorter) than it claimed: any extra bytes are left on the wire, so the
# next request's response is read starting mid-garbage instead of at its
# status line.
#
# `requests` is a list of character vectors, each one a request's header
# lines (no trailing blank line; that's added automatically). Returns a list
# of lists, each with `status_line`, `headers` (a named character vector with
# lowercased names) and `body` (raw).
raw_http_requests <- function(requests, host, port, timeout = 5) {
  con <- socketConnection(
    host = host,
    port = port,
    open = "r+b",
    blocking = TRUE,
    timeout = timeout
  )
  on.exit(close(con))

  # readBin() on a socket connection returns however many bytes are
  # immediately available, up to `n`; it does not block until all `n` have
  # arrived, even with blocking = TRUE. In particular, the response body is
  # written asynchronously after the headers (as a separate libuv write,
  # once the header write's own callback fires), so a read can easily race
  # ahead of it and see nothing yet. Poll briefly until `n` bytes have
  # arrived, the connection closes, or `timeout` elapses since the last byte
  # was received.
  read_exactly <- function(n) {
    result <- raw(0)
    deadline <- Sys.time() + timeout
    repeat {
      chunk <- readBin(con, "raw", n = n - length(result))
      if (length(chunk) > 0) {
        result <- c(result, chunk)
        deadline <- Sys.time() + timeout
      }
      if (length(result) >= n) {
        break
      }
      if (length(chunk) == 0) {
        if (Sys.time() > deadline) {
          break
        }
        Sys.sleep(0.01)
      }
    }
    result
  }

  read_line <- function() {
    bytes <- raw(0)
    repeat {
      b <- read_exactly(1)
      if (length(b) == 0) {
        break
      }
      bytes <- c(bytes, b)
      n <- length(bytes)
      if (n >= 2 && bytes[n - 1] == as.raw(0x0d) && bytes[n] == as.raw(0x0a)) {
        bytes <- bytes[seq_len(n - 2)]
        break
      }
    }
    rawToChar(bytes)
  }

  parse_header_line <- function(line) {
    idx <- regexpr(": ", line, fixed = TRUE)
    if (idx == -1) {
      return(NULL)
    }
    c(
      tolower(substr(line, 1, idx - 1)),
      substr(line, idx + 2, nchar(line))
    )
  }

  lapply(requests, function(request) {
    writeBin(
      charToRaw(paste0(paste(request, collapse = "\r\n"), "\r\n\r\n")),
      con
    )

    status_line <- read_line()

    header_lines <- character()
    repeat {
      line <- read_line()
      if (nchar(line) == 0) {
        break
      }
      header_lines <- c(header_lines, line)
    }
    parsed <- Filter(Negate(is.null), lapply(header_lines, parse_header_line))
    headers <- vapply(parsed, `[[`, character(1), 2)
    names(headers) <- vapply(parsed, `[[`, character(1), 1)

    content_length <- suppressWarnings(as.integer(unname(headers[
      "content-length"
    ])))
    body <- if (!is.na(content_length) && content_length > 0) {
      read_exactly(content_length)
    } else {
      raw(0)
    }

    list(status_line = status_line, headers = headers, body = body)
  })
}
