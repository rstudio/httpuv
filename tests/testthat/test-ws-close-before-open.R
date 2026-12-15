# Regression test of
# https://github.com/rstudio/httpuv/issues/256
#
# If the client drops a WebSocket connection after the handshake but before
# the R thread runs onWSOpen, the background thread clears the connection, so
# the R onWSOpen handler is skipped. The queued onWSClose still runs, for a
# connection that R never stored. That must not warn.

test_that("closing a WebSocket before R sees it open does not warn", {
  skip_on_cran()

  ws_opened <- FALSE
  port <- randomPort()
  srv <- startServer(
    "127.0.0.1",
    port,
    list(onWSOpen = function(ws) ws_opened <<- TRUE)
  )
  on.exit(srv$stop(), add = TRUE)

  # Wait without letting `later` run any callbacks.
  busy_wait <- function(secs) {
    start <- Sys.time()
    while (as.numeric(Sys.time() - start, units = "secs") < secs) {
      NULL
    }
  }

  # Braces keep `later` from running callbacks between these lines when the
  # test is pasted at the console.
  {
    con <- socketConnection("127.0.0.1", port, open = "r+b", blocking = FALSE)
    on.exit(try(close(con), silent = TRUE), add = TRUE)
    writeLines(
      c(
        "GET / HTTP/1.1",
        paste0("Host: 127.0.0.1:", port),
        "Upgrade: websocket",
        "Connection: Upgrade",
        "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==",
        "Sec-WebSocket-Version: 13",
        ""
      ),
      con,
      sep = "\r\n"
    )
    # The R thread must run some steps (such as onHeaders) before the server
    # sends the 101 response. Run queued callbacks one at a time and stop as
    # soon as the 101 arrives. At that point onWSOpen is queued but has not
    # run.
    status <- character()
    start <- Sys.time()
    while (length(status) == 0 && Sys.time() - start < 5) {
      later::run_now(0, all = FALSE)
      busy_wait(0.1)
      status <- readLines(con, n = 1)
    }
    expect_match(status, "^HTTP/1.1 101")
    close(con)

    # Let the background thread handle the dropped socket before the R thread
    # runs the queued onWSOpen.
    busy_wait(0.5)
  }

  expect_no_warning({
    for (i in 1:20) {
      later::run_now(0.01)
    }
  })
  # Confirms the race happened: R never saw the connection open.
  expect_false(ws_opened)
})
