skip_if_not_installed("curl")
library(curl)

test_that("Basic functionality", {
  s1 <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        list(
          status = 200L,
          headers = list('Content-Type' = 'text/html'),
          body = "server 1"
        )
      }
    )
  )
  expect_equal(length(listServers()), 1)

  s2 <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        list(
          status = 200L,
          headers = list('Content-Type' = 'text/html'),
          body = "server 2"
        )
      }
    )
  )
  expect_equal(length(listServers()), 2)

  r1 <- fetch(local_url("/", s1$getPort()), gzip = FALSE)
  r2 <- fetch(local_url("/", s2$getPort()))

  expect_equal(r1$status_code, 200)
  expect_equal(r2$status_code, 200)

  expect_identical(rawToChar(r1$content), "server 1")
  expect_identical(rawToChar(r2$content), "server 2")

  expect_identical(parse_headers_list(r1$headers)$`content-type`, "text/html")
  expect_identical(parse_headers_list(r1$headers)$`content-length`, "8")

  s1$stop()
  expect_equal(length(listServers()), 1)
  stopAllServers()
  expect_equal(length(listServers()), 0)
})


test_that("Empty and NULL headers are OK", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        if (req$PATH_INFO == "/null") {
          list(
            status = 200L,
            headers = NULL,
            body = ""
          )
        } else if (req$PATH_INFO == "/emptylist") {
          list(
            status = 200L,
            headers = list(),
            body = ""
          )
        } else if (req$PATH_INFO == "/noheaders") {
          list(
            status = 200L,
            body = ""
          )
        }
      }
    )
  )
  on.exit(s$stop())
  expect_equal(length(listServers()), 1)

  r <- fetch(local_url("/null", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, raw())

  r <- fetch(local_url("/emptylist", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, raw())

  r <- fetch(local_url("/noheaders", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, raw())
})


test_that("Content length depends on the presence of 'body'", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        if (req$PATH_INFO == "/ok") {
          list(
            status = 200L,
            headers = list('Content-Type' = 'text/html'),
            body = if (req$REQUEST_METHOD != "HEAD") raw()
          )
        } else if (req$PATH_INFO == "/nullbody") {
          list(
            status = 204L,
            headers = list('Content-Type' = 'text/html'),
            body = NULL
          )
        } else if (req$PATH_INFO == "/nobody") {
          list(
            status = 204L,
            headers = list('Content-Type' = 'text/html')
          )
        }
      }
    )
  )
  on.exit(s$stop())
  expect_equal(length(listServers()), 1)

  r1 <- fetch(local_url("/ok", s$getPort()), gzip = FALSE)
  # HEAD requests should not have a body.
  r2 <- fetch(local_url("/ok", s$getPort()), new_handle(nobody = TRUE))
  r3 <- fetch(local_url("/nullbody", s$getPort()))
  r4 <- fetch(local_url("/nobody", s$getPort()))

  expect_equal(r1$status_code, 200)
  expect_equal(r2$status_code, 200)
  expect_equal(r3$status_code, 204)
  expect_equal(r3$status_code, 204)

  expect_equal(length(r1$content), 0)
  expect_equal(length(r2$content), 0)
  expect_equal(length(r3$content), 0)
  expect_equal(length(r4$content), 0)

  expect_identical(parse_headers_list(r1$headers)$`content-length`, "0")
  # HEAD requests *can* have a content-length, but they don't have to.
  expect_identical(parse_headers_list(r2$headers)$`content-length`, NULL)
  expect_identical(parse_headers_list(r3$headers)$`content-length`, NULL)
  expect_identical(parse_headers_list(r4$headers)$`content-length`, NULL)
})

test_that("A user-supplied Date header replaces the default one (#447)", {
  user_date <- "Thu, 01 Jan 2015 00:00:00 GMT"
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        headers <- if (req$PATH_INFO == "/date") list(date = user_date)
        list(status = 200L, headers = headers, body = "")
      }
    )
  )
  on.exit(s$stop())

  date_lines <- function(path) {
    header_values(local_url(path, s$getPort()), "Date")
  }

  # User supplies Date: only that value is sent.
  expect_identical(date_lines("/date"), user_date)

  # User does not supply Date: one default Date is sent.
  expect_length(date_lines("/"), 1)
})

test_that("Accept-Encoding is read as a list of codings with weights", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        list(status = 200L, headers = list(), body = "hello")
      }
    )
  )
  on.exit(s$stop())

  # Send the request with these raw header lines, and return TRUE if the
  # response was gzipped.
  gzipped <- function(header_lines) {
    h <- curl::new_handle()
    curl::handle_setopt(h, httpheader = header_lines)
    enc <- header_values(
      local_url("/", s$getPort()),
      "Content-Encoding",
      handle = h,
      gzip = FALSE
    )
    identical(enc, "gzip")
  }
  accepts <- function(value) gzipped(paste0("Accept-Encoding: ", value))

  # Plain gzip, in a list, and the x-gzip alias.
  expect_true(accepts("gzip"))
  expect_true(accepts("deflate, gzip"))
  expect_true(accepts("gzip,deflate"))
  expect_true(accepts("x-gzip"))

  # Coding names ignore letter case.
  expect_true(accepts("GZIP"))
  expect_true(accepts("deflate, Gzip"))

  # Spaces and tabs around codings and parameters are ignored.
  expect_true(accepts("deflate ,\t gzip ; q=0.5 "))

  # A weight above 0 allows gzip; a weight of 0 means "not acceptable".
  expect_true(accepts("gzip;q=0.5"))
  expect_true(accepts("gzip;q=1"))
  expect_true(accepts("gzip;q=0.001"))
  expect_false(accepts("gzip;q=0"))
  expect_false(accepts("gzip;Q=0"))
  expect_false(accepts("gzip;q=0.000"))
  expect_false(accepts("gzip; q=0, deflate"))
  expect_false(accepts("deflate, x-gzip;q=0"))

  # Other parameters before or after q are skipped.
  expect_false(accepts("gzip;level=1;q=0"))
  expect_true(accepts("gzip;q=0.5;level=1"))

  # A q that isn't a valid qvalue ("0" or "1" with up to 3 decimals) is
  # ignored, so the weight stays 1.
  expect_true(accepts("gzip;q="))
  expect_true(accepts("gzip;q=abc"))
  expect_true(accepts("gzip;q=nan"))
  expect_true(accepts("gzip;q=-1"))
  expect_true(accepts("gzip;q=0x0"))
  expect_true(accepts("gzip;q=0.0000"))
  expect_true(accepts("gzip;q=1.5"))
  expect_true(accepts("gzip;q=1.000"))
  # "0." and "1." are valid qvalues.
  expect_false(accepts("gzip;q=0."))
  expect_true(accepts("gzip;q=1."))

  # Only the first q on an entry counts.
  expect_false(accepts("gzip;q=0;q=1"))
  expect_true(accepts("gzip;q=1;q=0"))
  expect_true(accepts("gzip;q=abc;q=0"))

  # A comma always splits the list, so "q=0,5" is "q=0" then a coding "5".
  expect_false(accepts("gzip;q=0,5"))

  # If gzip is listed more than once, the first entry decides.
  expect_false(accepts("gzip;q=0, x-gzip"))
  expect_true(accepts("x-gzip, gzip;q=0"))

  # Only a whole coding name counts, not text that contains "gzip".
  expect_false(accepts("gzipped"))
  expect_false(accepts("deflate"))
  expect_false(accepts("identity"))

  # "*" (any coding) is not treated as gzip, the same as before.
  expect_false(accepts("*"))

  # Empty and missing values.
  # (curl drops a header written as "Name: "; "Name;" sends it empty.)
  expect_false(gzipped("Accept-Encoding;"))
  expect_false(accepts(","))
  expect_false(gzipped(character(0)))

  # Repeated Accept-Encoding lines are joined into one list.
  expect_true(gzipped(c("Accept-Encoding: deflate", "Accept-Encoding: gzip")))
  expect_false(
    gzipped(c("Accept-Encoding: deflate", "Accept-Encoding: gzip;q=0"))
  )
})

test_that("Expect: 100-continue ignores letter case", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        list(status = 200L, headers = list(), body = "")
      }
    )
  )
  on.exit(s$stop())

  first_line <- function(expect) {
    res <- http_request_con(
      c(
        "POST / HTTP/1.1",
        "Host: 127.0.0.1",
        "Content-Length: 4",
        paste0("Expect: ", expect),
        "",
        "body"
      ),
      "127.0.0.1",
      s$getPort()
    )
    res[1]
  }

  expect_identical(first_line("100-continue"), "HTTP/1.1 100 Continue")
  expect_identical(first_line("100-Continue"), "HTTP/1.1 100 Continue")
  expect_identical(first_line("100-CONTINUE"), "HTTP/1.1 100 Continue")
  # Other values get no 100 Continue, only the final response.
  expect_identical(first_line("something-else"), "HTTP/1.1 200 OK")
})

test_that("Accept-Encoding weights don't depend on the decimal mark of the locale", {
  old <- Sys.getlocale("LC_NUMERIC")
  on.exit(suppressWarnings(Sys.setlocale("LC_NUMERIC", old)), add = TRUE)
  set <- FALSE
  for (loc in c(
    "de_DE.UTF-8",
    "de_DE.utf8",
    "fr_FR.UTF-8",
    "German_Germany.1252"
  )) {
    if (nzchar(suppressWarnings(Sys.setlocale("LC_NUMERIC", loc)))) {
      set <- TRUE
      break
    }
  }
  skip_if_not(set, "No locale with a comma decimal mark is available")

  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        list(status = 200L, headers = list(), body = "hello")
      }
    )
  )
  on.exit(s$stop(), add = TRUE)

  enc <- header_values(
    local_url("/", s$getPort()),
    "Content-Encoding",
    handle = curl::handle_setheaders(
      curl::new_handle(),
      "Accept-Encoding" = "gzip;q=0.5"
    ),
    gzip = FALSE
  )
  expect_identical(enc, "gzip")
})
