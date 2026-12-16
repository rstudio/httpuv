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
