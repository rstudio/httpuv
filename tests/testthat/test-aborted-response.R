# Regression test of
# https://github.com/rstudio/httpuv/issues/448
#
# When a keep-alive client disconnects while httpuv is still sending a
# response body, the body must still be released. Before the fix, the cancelled
# write was retried on the closed socket, the retry failed without a callback,
# and the response (with its data source) was never freed.

# Number of open file descriptors in this process (Unix only).
open_fd_count <- function() {
  length(list.files("/dev/fd"))
}

# Send a keep-alive GET, read part of the body, then disconnect.
abort_download <- function(port, path, min_bytes = 1e6) {
  con <- socketConnection("127.0.0.1", port, open = "r+b", blocking = FALSE)
  writeLines(
    c(
      paste("GET", path, "HTTP/1.1"),
      paste0("Host: 127.0.0.1:", port),
      ""
    ),
    con,
    sep = "\r\n"
  )
  received <- 0
  start <- Sys.time()
  while (received < min_bytes && Sys.time() - start < 10) {
    later::run_now(0.01)
    received <- received + length(readBin(con, "raw", 65536))
  }
  close(con)
  received
}

# Run the event loop until `done()` is TRUE or `timeout` seconds pass, so the
# background thread has time to see the disconnect and clean up.
wait_for <- function(done, timeout = 5) {
  start <- Sys.time()
  while (!done() && Sys.time() - start < timeout) {
    later::run_now(0.01)
  }
}

test_that("owned file body is released when a keep-alive client disconnects mid-transfer", {
  skip_on_cran()

  files <- character()
  port <- randomPort()
  srv <- startServer(
    "127.0.0.1",
    port,
    list(call = function(req) {
      f <- tempfile("owned-")
      writeBin(raw(30e6), f)
      files <<- c(files, f)
      list(
        status = 200L,
        headers = list("Content-Type" = "application/octet-stream"),
        body = list(file = f, owned = TRUE)
      )
    })
  )
  on.exit(srv$stop(), add = TRUE)

  if (.Platform$OS.type == "unix") {
    fds_before <- open_fd_count()
  }

  for (i in 1:3) {
    received <- abort_download(port, "/")
    # The client must disconnect after the body started but before it ended.
    expect_gt(received, 0)
    expect_lt(received, 30e6)
  }

  if (.Platform$OS.type == "unix") {
    # Owned files are unlinked when opened, so check for leaked descriptors.
    wait_for(function() open_fd_count() == fds_before)
    expect_equal(open_fd_count(), fds_before)
  } else {
    # On Windows, owned files are deleted when their handle is closed.
    wait_for(function() !any(file.exists(files)))
    expect_false(any(file.exists(files)))
  }
})

# Send a keep-alive GET on an open connection.
send_get <- function(con, port, path) {
  writeLines(
    c(
      paste("GET", path, "HTTP/1.1"),
      paste0("Host: 127.0.0.1:", port),
      ""
    ),
    con,
    sep = "\r\n"
  )
}

# Read until the received bytes end with `end`, or `timeout` seconds pass.
read_until <- function(con, end, timeout = 5) {
  received <- raw()
  end <- charToRaw(end)
  start <- Sys.time()
  while (Sys.time() - start < timeout) {
    later::run_now(0.01)
    received <- c(received, readBin(con, "raw", 65536))
    n <- length(received)
    if (n >= length(end) && identical(received[(n - length(end) + 1):n], end)) {
      break
    }
  }
  rawToChar(received)
}

# Read until the server closes the connection, or `timeout` seconds pass.
# Returns whether the connection was closed.
read_until_closed <- function(con, timeout = 5) {
  start <- Sys.time()
  while (Sys.time() - start < timeout) {
    later::run_now(0.01)
    # A readable socket with no data means the server closed it.
    if (socketSelect(list(con), timeout = 0.1)) {
      if (length(readBin(con, "raw", 65536)) == 0) {
        return(TRUE)
      }
    }
  }
  FALSE
}

test_that("body is released when the connection closes after a write finished but before its callback ran", {
  skip_on_cran()
  skip_on_os("windows")

  # A FIFO body lets the test decide when httpuv gets its next chunk of data.
  fifo_path <- tempfile("body-fifo-")
  expect_equal(system2("mkfifo", fifo_path), 0)
  on.exit(unlink(fifo_path), add = TRUE)
  # Open the FIFO for reading and writing, so httpuv's open() does not wait
  # for a writer and its reads wait for data instead of seeing end of file.
  writer <- fifo(fifo_path, "w+b", blocking = FALSE)
  on.exit(close(writer), add = TRUE)

  port <- randomPort()
  srv <- startServer(
    "127.0.0.1",
    port,
    list(call = function(req) {
      list(
        status = 200L,
        headers = list("Content-Type" = "application/octet-stream"),
        body = list(file = fifo_path)
      )
    })
  )
  # Runs after close(writer), which ends any read httpuv is waiting on.
  on.exit(srv$stop(), add = TRUE)

  fds_before <- open_fd_count()

  con <- socketConnection("127.0.0.1", port, open = "r+b", blocking = FALSE)
  on.exit(close(con), add = TRUE)
  send_get(con, port, "/")
  head <- read_until(con, "\r\n\r\n")
  expect_match(head, "^HTTP/1.1 200")

  # httpuv now waits for data from the empty FIFO. Send a bad request, so
  # httpuv closes the connection the next time it reads from the socket. The
  # client stays connected, so httpuv's writes keep succeeding until then.
  writeLines("BAD REQUEST", con, sep = "\r\n\r\n")

  # Feed the FIFO a small chunk at a time. Each chunk is written to the socket
  # right away, and its callback runs later and waits for the next chunk.
  # When httpuv reads the bad request, it closes the socket while a finished
  # write's callback has not run yet. Closing runs that callback, which reads
  # the next chunk and tries to write it to the closed socket. libuv rejects
  # that write, and the body must still be released, leaving only the
  # client's socket open.
  start <- Sys.time()
  while (open_fd_count() != fds_before + 1 && Sys.time() - start < 5) {
    writeBin(raw(100), writer)
    Sys.sleep(0.05)
  }
  expect_equal(open_fd_count(), fds_before + 1)
})

test_that("keep-alive connection is closed when reading the body fails mid-transfer", {
  skip_on_cran()
  skip_on_os("windows")

  # An odd size that no other test uses, so the file's descriptor can be found
  # by size below.
  size <- 30e6 + 4321
  f <- tempfile("body-")
  writeBin(raw(size), f)
  on.exit(unlink(f), add = TRUE)

  port <- randomPort()
  srv <- startServer(
    "127.0.0.1",
    port,
    list(call = function(req) {
      list(
        status = 200L,
        headers = list("Content-Type" = "application/octet-stream"),
        body = list(file = f)
      )
    })
  )
  on.exit(srv$stop(), add = TRUE)

  con <- socketConnection("127.0.0.1", port, open = "r+b", blocking = FALSE)
  on.exit(close(con), add = TRUE)

  # Start the large response and stop reading, so the server waits for room
  # in the socket before it reads more of the file.
  send_get(con, port, "/")
  received <- 0
  start <- Sys.time()
  while (received < 1e6 && Sys.time() - start < 10) {
    later::run_now(0.01)
    received <- received + length(readBin(con, "raw", 65536))
  }
  expect_gt(received, 0)

  # Find the server's descriptor for the file (the only open file of this
  # size) and close it, so the server's next read of the file fails (httpuv
  # prints "Error reading: 9"). The server then closes the same number again,
  # so nothing may open a file or socket until the read has failed.
  fd_paths <- list.files("/dev/fd", full.names = TRUE)
  info <- file.info(fd_paths)
  file_fd <- basename(fd_paths[which(!info$isdir & info$size == size)])
  expect_length(file_fd, 1)
  if (length(file_fd) != 1) {
    return()
  }
  parallel:::closeFD(as.integer(file_fd))

  # The body is now cut short, so the server must close the connection; the
  # client can't tell where a next response would start.
  expect_true(read_until_closed(con))
})
