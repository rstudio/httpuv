# Regression tests of
# https://github.com/rstudio/httpuv/issues/130

skip_if_not_installed("websocket")

# Start a server whose WebSocket close handlers are `close_handlers`, connect a
# client, close it, and run the event loop so the server handles the close.
# Errors that escape from later::run_now() are not caught here, so they reach
# the caller.
run_ws_close <- function(close_handlers) {
  server_opened <- FALSE
  random_port <- randomPort()

  srv <- startServer(
    "127.0.0.1",
    random_port,
    list(
      onWSOpen = function(ws) {
        server_opened <<- TRUE
        for (handler in close_handlers) {
          ws$onClose(handler)
        }
      }
    )
  )
  on.exit(srv$stop())

  # Braces keep later from running callbacks early if pasted at the console.
  {
    ws_client <- websocket::WebSocket$new(sprintf(
      "ws://127.0.0.1:%s",
      random_port
    ))
    ws_client$onOpen(function(event) ws_client$close())
  }

  loop_start <- as.numeric(Sys.time())
  while (!server_opened) {
    if (as.numeric(Sys.time()) - loop_start > 10) {
      stop("run loop timed out")
    }
    later::run_now(0.1)
  }

  # Give the client's close time to reach the server and the server's close
  # handlers time to run.
  close_start <- as.numeric(Sys.time())
  while (as.numeric(Sys.time()) - close_start < 1) {
    later::run_now(0.1)
  }
}

test_that("an error in a WebSocket onClose handler doesn't escape, and other handlers still run", {
  skip_on_cran()
  # try() prints the error; keep it out of the test output.
  op <- options(show.error.messages = FALSE)
  on.exit(options(op))

  later_ran <- FALSE
  expect_no_error(
    run_ws_close(list(
      function() stop("boom in onClose"),
      function() later_ran <<- TRUE
    ))
  )
  expect_true(later_ran)
})

test_that("an interrupt in a WebSocket onClose handler doesn't escape", {
  skip_on_cran()
  close_ran <- FALSE

  # Pressing Ctrl-C while a handler runs signals an interrupt condition, and R
  # then jumps out of the handler. Here, the outer tryCatch() makes R jump out
  # of the handler the same way. Rcpp turns that jump into a C++ exception.
  # Before the fix, later reported that exception as an R error:
  # "c++ exception (unknown reason)".
  expect_no_error(
    result <- tryCatch(
      {
        run_ws_close(list(
          function() {
            close_ran <<- TRUE
            signalCondition(structure(
              class = c("interrupt", "condition"),
              list()
            ))
          }
        ))
        "returned normally"
      },
      interrupt = function(e) "interrupt escaped"
    )
  )
  expect_true(close_ran)
  expect_identical(result, "returned normally")
})
