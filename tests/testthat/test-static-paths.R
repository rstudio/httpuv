skip_if_not_installed("curl")
library(curl)

index_file_content <- raw_file_content(test_path("apps/content/index.html"))
data_file_content <- raw_file_content(test_path("apps/content/data.txt"))
subdir_index_file_content <- raw_file_content(test_path(
  "apps/content/subdir/index.html"
))
index_file_1_content <- raw_file_content(test_path("apps/content_1/index.html"))

test_that("Basic static file serving", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      staticPaths = list(
        # Testing out various leading and trailing slashes
        "/" = test_path("apps/content"),
        "/1" = test_path("apps/content"),
        "/2/" = test_path("apps/content/"),
        "3" = test_path("apps/content"),
        "4/" = test_path("apps/content/")
      ),
      staticPathOptions = staticPathOptions(
        headers = list("Test-Code-Path" = "C++")
      )
    )
  )
  on.exit(s$stop())

  # Fetch index.html
  r <- fetch(local_url("/", s$getPort()), gzip = FALSE)
  expect_equal(r$status_code, 200)
  expect_identical(r$content, index_file_content)

  # index.html for subdirectory
  r_subdir <- fetch(local_url("/subdir", s$getPort()))
  expect_equal(r_subdir$status_code, 200)
  expect_identical(r_subdir$content, subdir_index_file_content)

  h <- parse_headers_list(r$headers)
  expect_equal(as.integer(h$`content-length`), length(index_file_content))
  expect_equal(as.integer(h$`content-length`), length(r$content))
  expect_identical(h$`content-type`, "text/html; charset=utf-8")
  expect_identical(h$`test-code-path`, "C++")
  # Check that response time is within 1 minute of now. (Possible DST problems?)
  expect_true(
    abs(as.numeric(parse_http_date(h$date)) - as.numeric(Sys.time())) < 60
  )

  # Testing index for other paths
  r1 <- fetch(local_url("/1", s$getPort()), gzip = FALSE)
  h1 <- parse_headers_list(r1$headers)
  expect_identical(r$content, r1$content)
  expect_identical(h$`content-length`, h1$`content-length`)
  expect_identical(h$`content-type`, h1$`content-type`)

  r2 <- fetch(local_url("/1/", s$getPort()), gzip = FALSE)
  h2 <- parse_headers_list(r2$headers)
  expect_identical(r$content, r2$content)
  expect_identical(h$`content-length`, h2$`content-length`)
  expect_identical(h$`content-type`, h2$`content-type`)

  r3 <- fetch(local_url("/1/index.html", s$getPort()), gzip = FALSE)
  h3 <- parse_headers_list(r3$headers)
  expect_identical(r$content, r3$content)
  expect_identical(h$`content-length`, h3$`content-length`)
  expect_identical(h$`content-type`, h3$`content-type`)

  # Missing file (404)
  r <- fetch(local_url("/foo", s$getPort()), gzip = FALSE)
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 404)
  expect_identical(rawToChar(r$content), "404 Not Found\n")
  expect_equal(h$`content-length`, "14")

  # Missing directory in path (404)
  r <- fetch(local_url("/foo/bar", s$getPort()), gzip = FALSE)
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 404)
  expect_identical(rawToChar(r$content), "404 Not Found\n")
  expect_equal(h$`content-length`, "14")

  # MIME types for other files
  r <- fetch(local_url("/mtcars.csv", s$getPort()))
  h <- parse_headers_list(r$headers)
  expect_equal(h$`content-type`, "text/csv")

  r <- fetch(local_url("/data.txt", s$getPort()))
  h <- parse_headers_list(r$headers)
  expect_equal(h$`content-type`, "text/plain")
})


test_that("Missing file fallthrough", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        return(list(
          status = 404,
          headers = list("Test-Code-Path" = "R"),
          body = paste0("404 file not found: ", req$PATH_INFO)
        ))
      },
      staticPaths = list(
        # Testing out various leading and trailing slashes
        "/" = staticPath(
          test_path("apps/content"),
          indexhtml = FALSE,
          fallthrough = TRUE
        )
      )
    )
  )
  on.exit(s$stop())

  r <- fetch(local_url("/", s$getPort()))
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 404)
  expect_identical(h$`test-code-path`, "R")
  expect_identical(rawToChar(r$content), "404 file not found: /")
})


test_that("Longer paths override shorter ones", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      staticPaths = list(
        # Testing out various leading and trailing slashes
        "/" = test_path("apps/content"),
        "/a" = staticPath(
          test_path("apps/content"),
          indexhtml = FALSE
        ),
        "/a/b" = staticPath(
          test_path("apps/content"),
          indexhtml = NULL
        ),
        "/a/b/c" = staticPath(
          test_path("apps/content"),
          indexhtml = TRUE
        )
      )
    )
  )
  on.exit(s$stop())

  r <- fetch(local_url("/", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, index_file_content)

  r <- fetch(local_url("/a/", s$getPort()))
  expect_equal(r$status_code, 404)

  # When NULL, option values are not inherited from the parent dir, "/a";
  # they're inherited from the overall options for the app.
  r <- fetch(local_url("/a/b", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, index_file_content)

  r <- fetch(local_url("/a/b/c", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, index_file_content)
})


test_that("Options and option inheritance", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        return(list(
          status = 404,
          headers = list("Test-Code-Path" = "R"),
          body = paste0("404 file not found: ", req$PATH_INFO)
        ))
      },
      staticPaths = list(
        "/default" = staticPath(test_path("apps/content")),
        # This path overrides options
        "/override" = staticPath(
          test_path("apps/content"),
          indexhtml = FALSE,
          fallthrough = TRUE,
          html_charset = "ISO-8859-1",
          headers = list("Test-Code-Path" = "C++2")
        ),
        # This path unsets some options
        "/unset" = staticPath(
          test_path("apps/content"),
          html_charset = "",
          headers = list()
        )
      ),
      staticPathOptions = staticPathOptions(
        indexhtml = TRUE,
        fallthrough = FALSE,
        headers = list("Test-Code-Path" = "C++")
      )
    )
  )
  on.exit(s$stop())

  r <- fetch(local_url("/default", s$getPort()))
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 200)
  expect_identical(h$`content-type`, "text/html; charset=utf-8")
  expect_identical(h$`test-code-path`, "C++")
  expect_identical(r$content, index_file_content)

  r <- fetch(local_url("/override", s$getPort()))
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 404)
  expect_identical(h$`test-code-path`, "R")
  expect_identical(rawToChar(r$content), "404 file not found: /override")

  r <- fetch(local_url("/override/index.html", s$getPort()))
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 200)
  expect_identical(h$`test-code-path`, "C++2")
  expect_identical(h$`content-type`, "text/html; charset=ISO-8859-1")

  r <- fetch(local_url("/unset", s$getPort()))
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 200)
  expect_false("test-code-path" %in% names(h))
  expect_identical(h$`content-type`, "text/html")
  expect_identical(r$content, index_file_content)

  r <- fetch(local_url("/unset/index.html", s$getPort()))
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 200)
  expect_false("test-code-path" %in% names(h))
  expect_identical(h$`content-type`, "text/html")
  expect_identical(r$content, index_file_content)
})


test_that("Excluding subpaths", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        # Return a 403 for the R code path; the C++ code path will return 404
        # for missing files.
        return(list(
          status = 403,
          headers = list("Test-Code-Path" = "R"),
          body = paste0("403 forbidden: ", req$PATH_INFO)
        ))
      },
      staticPaths = list(
        "/" = staticPath(test_path("apps/content")),
        "/exclude" = excludeStaticPath(),
        "/subdi" = excludeStaticPath(),

        "/a" = staticPath(test_path("apps/content")),
        "/a/exclude" = excludeStaticPath(),
        "/a/mtcars.csv" = excludeStaticPath()
      )
    )
  )
  on.exit(s$stop())

  exclude_subdir_index_file_content <- raw_file_content(test_path(
    "apps/content/exclude/subdir/index.html"
  ))

  # Basic test
  r <- fetch(local_url("/", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, index_file_content)
  r <- fetch(local_url("/subdir", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, subdir_index_file_content)
  r <- fetch(local_url("/exclude", s$getPort()))
  expect_equal(r$status_code, 403)
  r <- fetch(local_url("/exclude/index.html", s$getPort()))
  expect_equal(r$status_code, 403)
  r <- fetch(local_url("/exclude/subdir", s$getPort()))
  expect_equal(r$status_code, 403)
  r <- fetch(local_url("/exclude/subdir/index.html", s$getPort()))
  expect_equal(r$status_code, 403)

  # Include directories underneath excluded dir.
  s$setStaticPath("exclude/include" = test_path("apps/content"))
  r <- fetch(local_url("/exclude/include", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, index_file_content)

  s$setStaticPath("exclude/subdir" = test_path("apps/content/exclude/subdir"))
  r <- fetch(local_url("/exclude/subdir", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, exclude_subdir_index_file_content)

  # A file that is not specifically excluded will use the C++ 404 path.
  r <- fetch(local_url("/nonexistent.txt", s$getPort()))
  expect_equal(r$status_code, 404)

  # Fallthrough. Behavior should be unchanged except for non-existent files that
  # are NOT in the excluded path.
  s$setStaticPathOption(fallthrough = TRUE)
  # Now, a file that is not specifically excluded will use the R 403 path
  r <- fetch(local_url("/nonexistent.txt", s$getPort()))
  expect_equal(r$status_code, 403)
  s$setStaticPathOption(fallthrough = FALSE)

  # Partial name matching ("subdi" was excluded) doesn't work.
  r <- fetch(local_url("/subdir", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, subdir_index_file_content)

  # Specific files
  r <- fetch(local_url("/a/", s$getPort()))
  expect_equal(r$status_code, 200)
  r <- fetch(local_url("/a/mtcars.csv", s$getPort()))
  expect_equal(r$status_code, 403)
  # A file that is not specifically excluded will use the C++ 404 path.
  r <- fetch(local_url("/file/nonexistent.txt", s$getPort()))
  expect_equal(r$status_code, 404)
})

test_that("Header validation", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        if (!identical(req$HTTP_TEST_VALIDATION, "aaa")) {
          return(list(
            status = 403,
            headers = list("Test-Code-Path" = "R"),
            body = "403 Forbidden\n"
          ))
        }
        return(list(
          status = 200,
          headers = list("Test-Code-Path" = "R"),
          body = "200 OK\n"
        ))
      },
      staticPaths = list(
        "/default" = staticPath(test_path("apps/content")),
        # This path overrides validation
        "/override" = staticPath(
          test_path("apps/content"),
          validation = c('"Test-Validation-1" == "bbb"')
        ),
        # This path unsets validation
        "/unset" = staticPath(
          test_path("apps/content"),
          validation = character()
        ),
        # Fall through to R
        "/fallthrough" = staticPath(
          test_path("apps/content"),
          fallthrough = TRUE
        )
      ),
      staticPathOptions = staticPathOptions(
        headers = list("Test-Code-Path" = "C++"),
        validation = c('"Test-Validation" == "aaa"')
      )
    )
  )
  on.exit(s$stop())

  r <- fetch(local_url("/default", s$getPort()))
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 403)
  # This header doesn't get set. Should it?
  expect_false("test-code-path" %in% names(h))
  expect_identical(rawToChar(r$content), "403 Forbidden\n")

  r <- fetch(
    local_url("/default", s$getPort()),
    handle_setheaders(new_handle(), "test-validation" = "aaa")
  )
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 200)
  expect_identical(h$`test-code-path`, "C++")
  expect_identical(r$content, index_file_content)

  # Check case insensitive
  r <- fetch(
    local_url("/default", s$getPort()),
    handle_setheaders(new_handle(), "tesT-ValidatioN" = "aaa")
  )
  expect_equal(r$status_code, 200)

  r <- fetch(local_url("/unset", s$getPort()))
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 200)
  expect_identical(h$`test-code-path`, "C++")
  expect_identical(r$content, index_file_content)

  # When fallthrough=TRUE, the header validation is still checked before falling
  # through to the R code path.
  r <- fetch(local_url("/fallthrough/missingfile", s$getPort()))
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 403)
  # This header doesn't get set. Should it?
  expect_false("test-code-path" %in% names(h))
  expect_identical(rawToChar(r$content), "403 Forbidden\n")

  r <- fetch(
    local_url("/fallthrough/missingfile", s$getPort()),
    handle_setheaders(new_handle(), "test-validation" = "aaa")
  )
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 200)
  expect_identical(h$`test-code-path`, "R")
  expect_identical(rawToChar(r$content), "200 OK\n")
})


test_that("Dynamically changing paths", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        list(
          status = 500,
          headers = list("Test-Code-Path" = "R"),
          body = "500 Internal Server Error\n"
        )
      },
      staticPaths = list(
        "/static" = test_path("apps/content")
      )
    )
  )
  on.exit(s$stop())

  r <- fetch(local_url("/static", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, index_file_content)

  # Replace with different static path and options
  s$setStaticPath(
    "/static" = staticPath(
      test_path("apps/content_1"),
      indexhtml = FALSE
    )
  )

  r <- fetch(local_url("/static", s$getPort()))
  expect_equal(r$status_code, 404)

  r <- fetch(local_url("/static/index.html", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, index_file_1_content)

  # Remove static path
  s$removeStaticPath("/static")

  expect_equal(length(s$getStaticPaths()), 0)

  r <- fetch(local_url("/static", s$getPort()))
  expect_equal(r$status_code, 500)
  h <- parse_headers_list(r$headers)
  expect_identical(h$`test-code-path`, "R")
  expect_identical(rawToChar(r$content), "500 Internal Server Error\n")

  # Add static path
  s$setStaticPath(
    "/static_new" = test_path("apps/content")
  )
  r <- fetch(local_url("/static_new", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(r$content, index_file_content)
})


test_that("Dynamically changing options", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        list(
          status = 500,
          headers = list("Test-Code-Path" = "R"),
          body = "500 Internal Server Error\n"
        )
      },
      staticPaths = list(
        "/static" = test_path("apps/content")
      )
    )
  )
  on.exit(s$stop())

  r <- fetch(local_url("/static", s$getPort()))
  expect_equal(r$status_code, 200)

  s$setStaticPathOption(indexhtml = FALSE)
  r <- fetch(local_url("/static", s$getPort()))
  expect_equal(r$status_code, 404)

  s$setStaticPathOption(fallthrough = TRUE)
  r <- fetch(local_url("/static", s$getPort()))
  expect_equal(r$status_code, 500)

  s$setStaticPathOption(
    indexhtml = TRUE,
    headers = list("Test-Headers" = "aaa"),
    validation = c('"Test-Validation" == "aaa"')
  )
  r <- fetch(local_url("/static", s$getPort()))
  expect_equal(r$status_code, 403)
  r <- fetch(
    local_url("/static", s$getPort()),
    handle_setheaders(new_handle(), "test-validation" = "aaa")
  )
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 200)
  expect_identical(h$`test-headers`, "aaa")

  # Unset some options
  s$setStaticPathOption(
    headers = list(),
    validation = character()
  )
  r <- fetch(local_url("/static", s$getPort()))
  h <- parse_headers_list(r$headers)
  expect_equal(r$status_code, 200)
  expect_false("test-headers" %in% h)
})


test_that("Escaped characters in paths", {
  # Need to create files with weird names
  static_dir <- tempfile("httpuv_test")
  dir.create(static_dir)
  # Use writeBin() instead of cat() because in Windows, cat() will convert "\n"
  # to "\r\n".
  writeBin(
    charToRaw("This is file content.\n"),
    file.path(static_dir, "file with space.txt")
  )
  on.exit(unlink(static_dir, recursive = TRUE))

  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        list(
          status = 500,
          headers = list("Test-Code-Path" = "R"),
          body = "500 Internal Server Error\n"
        )
      },
      staticPaths = list(
        "/static" = static_dir
      )
    )
  )
  on.exit(s$stop(), add = TRUE)

  r <- fetch(local_url("/static/file%20with%20space.txt", s$getPort()))
  expect_equal(r$status_code, 200)
  expect_identical(rawToChar(r$content), "This is file content.\n")
})


test_that("Paths with ..", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        list(
          status = 404,
          headers = list("Test-Code-Path" = "R"),
          body = "404 Not Found\n"
        )
      },
      staticPaths = list(
        "/static" = test_path("apps/content")
      )
    )
  )
  on.exit(s$stop())

  # Need to use http_request_con() instead of fetch() to send custom requests
  # with "..".
  res <- http_request_con("GET /", "127.0.0.1", s$getPort())
  expect_identical(res[1], "HTTP/1.1 404 Not Found")
  expect_true(any(grepl("^Test-Code-Path: R$", res, ignore.case = TRUE)))

  res <- http_request_con("GET /static", "127.0.0.1", s$getPort())
  expect_identical(res[1], "HTTP/1.1 200 OK")

  # The presence of a ".." path segment results in a 400.
  res <- http_request_con("GET /static/..", "127.0.0.1", s$getPort())
  expect_identical(res[1], "HTTP/1.1 400 Bad Request")

  res <- http_request_con("GET /static/../", "127.0.0.1", s$getPort())
  expect_identical(res[1], "HTTP/1.1 400 Bad Request")

  res <- http_request_con("GET /static/../static", "127.0.0.1", s$getPort())
  expect_identical(res[1], "HTTP/1.1 400 Bad Request")

  # ".." is valid as part of a path segment (but we'll get 404's since the files
  # don't actually exist).
  res <- http_request_con("GET /static/..foo", "127.0.0.1", s$getPort())
  expect_identical(res[1], "HTTP/1.1 404 Not Found")
  expect_false(any(grepl("^Test-Code-Path: R$", res, ignore.case = TRUE)))

  res <- http_request_con("GET /static/foo..", "127.0.0.1", s$getPort())
  expect_identical(res[1], "HTTP/1.1 404 Not Found")
  expect_false(any(grepl("^Test-Code-Path: R$", res, ignore.case = TRUE)))

  res <- http_request_con("GET /static/foo../", "127.0.0.1", s$getPort())
  expect_identical(res[1], "HTTP/1.1 404 Not Found")
  expect_false(any(grepl("^Test-Code-Path: R$", res, ignore.case = TRUE)))
})

test_that("Paths with backslash", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        list(
          status = 400,
          headers = list("Test-Code-Path" = "R"),
          body = "400 Bad Request\n"
        )
      },
      staticPaths = list(
        "/static" = test_path("apps/content")
      )
    )
  )
  on.exit(s$stop())

  # Need to use http_request_con() instead of fetch() to send custom requests
  # with "..".
  # When a backslash is in path, should fall through to R code path.

  # Raw backslash
  res <- http_request_con("GET /static\\index.html", "127.0.0.1", s$getPort())
  expect_identical(res[1], "HTTP/1.1 400 Bad Request")
  expect_true(any(grepl("^Test-Code-Path: R$", res, ignore.case = TRUE)))

  # Escaped backslash
  res <- http_request_con("GET /static%5cindex.html", "127.0.0.1", s$getPort())
  expect_identical(res[1], "HTTP/1.1 400 Bad Request")
  expect_true(any(grepl("^Test-Code-Path: R$", res, ignore.case = TRUE)))

  # Raw backslash with ..
  res <- http_request_con(
    "GET /static/..\\index.html",
    "127.0.0.1",
    s$getPort()
  )
  expect_identical(res[1], "HTTP/1.1 400 Bad Request")
  expect_true(any(grepl("^Test-Code-Path: R$", res, ignore.case = TRUE)))

  # Escaped backslash with ..
  res <- http_request_con(
    "GET /static/..%5cindex.html",
    "127.0.0.1",
    s$getPort()
  )
  expect_identical(res[1], "HTTP/1.1 400 Bad Request")
  expect_true(any(grepl("^Test-Code-Path: R$", res, ignore.case = TRUE)))
})

test_that("HEAD, POST, PUT requests", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      call = function(req) {
        list(
          status = 404,
          headers = list("Test-Code-Path" = "R"),
          body = "404 Not Found\n"
        )
      },
      staticPaths = list(
        "/static" = test_path("apps/content")
      )
    )
  )
  on.exit(s$stop())

  # The GET results, for comparison to HEAD.
  r_get <- fetch(local_url("/static", s$getPort()), gzip = FALSE)
  h_get <- parse_headers_list(r_get$headers)

  # HEAD is OK.
  # Note the weird interface for a HEAD request:
  # https://github.com/jeroen/curl/issues/24
  r <- fetch(
    local_url("/static", s$getPort()),
    new_handle(nobody = TRUE),
    gzip = FALSE
  )
  expect_equal(r$status_code, 200)
  expect_true(length(r$content) == 0) # No message body for HEAD
  h <- parse_headers_list(r$headers)
  # Headers should match GET request, except for date.
  expect_identical(
    h[setdiff(names(h), "date")],
    h_get[setdiff(names(h_get), "date")]
  )

  # POST and PUT are not OK
  r <- fetch(
    local_url("/static", s$getPort()),
    handle_setopt(new_handle(), customrequest = "POST")
  )
  expect_equal(r$status_code, 400)

  r <- fetch(
    local_url("/static", s$getPort()),
    handle_setopt(new_handle(), customrequest = "PUT")
  )
  expect_equal(r$status_code, 400)
})


test_that("Last-Modified and If-Modified-Since headers", {
  s <- startServer(
    "127.0.0.1",
    randomPort(),
    list(
      staticPaths = list(
        "/" = staticPath(
          test_path("apps/content"),
          headers = list(
            "ETag" = "abc",
            "Cache-Control" = "max-age=12345",
            "Other" = "xyz"
          )
        )
      )
    )
  )
  on.exit(s$stop())

  # mtime of the target file, rounded down to nearest second.
  file_mtime <- as.POSIXct(trunc(
    file.info(test_path("apps/content/mtcars.csv"))$mtime
  ))

  # First time retrieving: no Last-Modified header.
  r <- fetch(local_url("/mtcars.csv", s$getPort()))
  h <- parse_headers_list(r$headers)
  http_mtime <- r$modified
  expect_equal(as.character(file_mtime), as.character(http_mtime))

  # Use the Last-Modified value in the If-Modified-Since header.
  r1 <- fetch(
    local_url("/mtcars.csv", s$getPort()),
    handle_setheaders(new_handle(), "If-Modified-Since" = h$`last-modified`)
  )
  expect_identical(r1$status_code, 304L)
  expect_true(length(r1$content) == 0)
  h1 <- parse_headers_list(r1$headers)
  # A 304 response should contain only the following headers (and must contain
  # them if the corresponding 200 response would have them):
  # Cache-Control, Content-Location, Date, ETag, Expires, Vary
  # https://httpstatuses.io/304
  expect_identical(
    h[c("cache-control", "etag")],
    h1[c("cache-control", "etag")]
  )
  # The Date header differs from the previous response because the request was
  # made at a different time. We just need to check that it's present.
  expect_true("date" %in% names(h1))

  # The mtime plus 1 second should result in a 304.
  r1 <- fetch(
    local_url("/mtcars.csv", s$getPort()),
    handle_setheaders(
      new_handle(),
      "If-Modified-Since" = http_date_string(file_mtime + 1)
    )
  )
  expect_identical(r1$status_code, 304L)

  # Last-Modified header minus 1 second should result in a regular 200 response.
  r1 <- fetch(
    local_url("/mtcars.csv", s$getPort()),
    handle_setheaders(
      new_handle(),
      "If-Modified-Since" = http_date_string(file_mtime - 1)
    )
  )
  expect_identical(r1$status_code, 200L)
  h1 <- parse_headers_list(r1$headers)
  expect_identical(h[setdiff(names(h), "date")], h1[setdiff(names(h1), "date")])

  # Malformed If-Modified-Since value should be ignored.
  #
  # First, a date far in the future should result in 304. Note that the 2038
  # date is used here because on 32-bit Windows, dates that are beyond
  # 2038-01-19 will overflow and wrap around, and this request will get a 200
  # instead of 304. Other platforms seem not to have this limitation.
  r1 <- fetch(
    local_url("/mtcars.csv", s$getPort()),
    handle_setheaders(
      new_handle(),
      "If-Modified-Since" = "Mon, 01 Jan 2038 12:00:00 GMT"
    )
  )
  expect_identical(r1$status_code, 304L)
  # Next, almost the same date, but slightly malformed, should result in 200.
  r1 <- fetch(
    local_url("/mtcars.csv", s$getPort()),
    handle_setheaders(
      new_handle(),
      "If-Modified-Since" = "Mon, 01 Jan 2038 12:100:00 GMT"
    )
  )
  expect_identical(r1$status_code, 200L)
})


test_that("Paths with non-ASCII characters", {
  # Workaround for https://github.com/rstudio/httpuv/issues/264
  # On Unix platforms that are using a non-UTF-8 locale, don't do these tests.
  testthat::skip_if(
    .Platform$OS.type == "unix" && !l10n_info()[["UTF-8"]],
    "Skipping non-ASCII path tests on UTF-8 Unix system"
  )

  # "apps/fü", in UTF-8 encoding.
  nonascii_path <- test_path("apps/f\U00FC")
  dir.create(nonascii_path)
  on.exit(unlink(nonascii_path, recursive = TRUE))

  index_file_path <- file.path(nonascii_path, "index.html")
  writeLines("Hello world!", index_file_path)
  file_content <- raw_file_content(index_file_path)

  s <- startServer(
    "0.0.0.0",
    randomPort(),
    list(
      call = function(req) {
        list(
          status = 200L,
          headers = list('Content-Type' = 'text/html'),
          body = "R code path"
        )
      },
      staticPaths = list(
        "/f\U00FC" = nonascii_path,
        "/foo" = nonascii_path
      )
    )
  )
  on.exit(s$stop(), add = TRUE)

  # URL-encoded non-ASCII URL path, which maps to non-ASCII local path.
  r <- fetch(local_url("/f%C3%BC", s$getPort()))
  expect_identical(r$status_code, 200L)
  expect_identical(r$content, file_content)

  # ASCII URL path, which maps to non-ASCII local path.
  r <- fetch(local_url("/foo", s$getPort()))
  expect_identical(r$status_code, 200L)
  expect_identical(r$content, file_content)
})


test_that("Range headers", {
  s <- startServer("127.0.0.1", randomPort(),
    list(
      staticPaths = list(
        "/" = staticPath(test_path("apps/content"))
      )
    )
  )
  on.exit(s$stop())

  file_size <- file.info(test_path("apps/content/mtcars.csv"))$size
  file_content <- raw_file_content(test_path("apps/content/mtcars.csv"))

  # Invalid syntax, unknown units, multi-range and last < first are all
  # ignored, falling back to a normal 200 response, rather than erroring
  # (RFC 9110 14.2 permits, but does not require, a server to reject a Range
  # header it can't use).
  h <- new_handle()
  for (range in c(
    "bytes=500-100",         # last < first
    "bytes=notanumber-500",  # garbage first-byte-pos
    "bytes=0-notanumber",    # garbage last-byte-pos
    "bytes=500-100, 1000-",  # multi-range (and last < first)
    "bytes=0-500, 1000-",    # multi-range
    "bytes=0-500,1000-2000", # multi-range, no space after comma
    "bytes=500",             # no '-' at all
    "bytes=5x-10",           # garbage character in first-byte-pos
    "bytes=0--5",            # '-' is not a digit
    "bytes= 5-10",           # leading space
    "bytes=+5-10",           # '+' sign
    "items=0-10",            # unrecognized unit
    "invalid"                # not even an attempt at the right syntax
  )) {
    handle_setheaders(h, "Range" = range)
    r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
    expect_identical(r$status_code, 200L, info = range)
    expect_identical(r$content, file_content, info = range)
  }

  # bytes=-0 is a suffix-length range that selects zero bytes, so it's
  # unsatisfiable (distinct from a bare "-0" being invalid syntax).
  handle_setheaders(h, "Range" = "bytes=-0")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 416L)

  # A first-byte-pos large enough to overflow uint64_t is unsatisfiable, just
  # like any other first-byte-pos beyond the end of the file.
  handle_setheaders(h, "Range" = "bytes=99999999999999999999-")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 416L)

  # A suffix-length large enough to overflow uint64_t is still "longer than
  # the file", so (consistent with any other too-long suffix) it selects the
  # whole file.
  handle_setheaders(h, "Range" = "bytes=-99999999999999999999")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(
    parse_headers_list(r$headers)$`content-range`,
    sprintf("bytes 0-%d/%d", file_size - 1, file_size)
  )
  expect_identical(r$content, file_content)

  # Range starts beyond file length.
  handle_setheaders(h, "Range" = "bytes=10000-20000")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 416L)
  expect_identical(
    parse_headers_list(r$headers)$`content-range`,
    sprintf("bytes */%d", file_size)
  )

  # Range starts *exactly* one byte beyond file size.
  handle_setheaders(h, "Range" = sprintf("bytes=%d-20000", file_size))
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 416L)

  # A suffix-length range (bytes=-N), now supported.
  handle_setheaders(h, "Range" = "bytes=-500")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(
    parse_headers_list(r$headers)$`content-range`,
    sprintf("bytes %d-%d/%d", file_size - 500, file_size - 1, file_size)
  )
  expect_identical(r$content, file_content[(file_size - 499):file_size])

  # A suffix-length range longer than the file selects the whole file.
  handle_setheaders(h, "Range" = sprintf("bytes=-%d", file_size + 1000))
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(
    parse_headers_list(r$headers)$`content-range`,
    sprintf("bytes 0-%d/%d", file_size - 1, file_size)
  )
  expect_identical(r$content, file_content)

  # Start of a file.
  handle_setheaders(h, "Range" = "bytes=0-499")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(
    parse_headers_list(r$headers)$`content-range`,
    sprintf("bytes 0-499/%d", file_size)
  )
  expect_equal(length(r$content), 500)
  expect_identical(r$content, file_content[1:500])

  # Exactly 1 byte.
  handle_setheaders(h, "Range" = "bytes=0-0")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(
    parse_headers_list(r$headers)$`content-range`,
    sprintf("bytes 0-0/%d", file_size)
  )
  expect_equal(length(r$content), 1)
  expect_identical(r$content, file_content[1])

  # Starting at offset 1.
  handle_setheaders(h, "Range" = "bytes=1-1")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(
    parse_headers_list(r$headers)$`content-range`,
    sprintf("bytes 1-1/%d", file_size)
  )
  expect_identical(r$content, file_content[2])

  handle_setheaders(h, "Range" = "bytes=1-")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(
    parse_headers_list(r$headers)$`content-range`,
    sprintf("bytes 1-%d/%d", file_size - 1, file_size)
  )
  expect_identical(r$content, file_content[2:file_size])

  # Exactly all bytes (0 to size - 1).
  handle_setheaders(h, "Range" = sprintf("bytes=0-%d", file_size - 1))
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(
    parse_headers_list(r$headers)$`content-range`,
    sprintf("bytes 0-%d/%d", file_size - 1, file_size)
  )
  expect_equal(length(r$content), file_size)
  expect_identical(r$content, file_content)

  # Last-byte-pos equal to size is past EOF; the valid last index is size - 1.
  handle_setheaders(h, "Range" = sprintf("bytes=0-%d", file_size))
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(
    parse_headers_list(r$headers)$`content-range`,
    sprintf("bytes 0-%d/%d", file_size - 1, file_size)
  )
  expect_identical(r$content, file_content)

  # End of a file.
  handle_setheaders(h, "Range" = "bytes=1000-")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(
    parse_headers_list(r$headers)$`content-range`,
    sprintf("bytes 1000-%d/%d", file_size - 1, file_size)
  )
  expect_equal(length(r$content), (file_size - 1000))
  expect_identical(r$content, file_content[1001:file_size])

  # End of a smaller file than expected (clamped end).
  handle_setheaders(h, "Range" = "bytes=1000-2000")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(
    parse_headers_list(r$headers)$`content-range`,
    sprintf("bytes 1000-%d/%d", file_size - 1, file_size)
  )
  expect_equal(length(r$content), (file_size - 1000))
  expect_identical(r$content, file_content[1001:file_size])

  # The last 1 byte.
  handle_setheaders(h, "Range" = sprintf("bytes=%d-2000", file_size - 1))
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(
    parse_headers_list(r$headers)$`content-range`,
    sprintf("bytes %d-%d/%d", file_size - 1, file_size - 1, file_size)
  )
  expect_equal(length(r$content), 1)
  expect_identical(r$content, file_content[file_size])
})


test_that("Range is ignored on an empty file", {
  empty_dir <- tempfile("httpuv_test_empty")
  dir.create(empty_dir)
  on.exit(unlink(empty_dir, recursive = TRUE))
  file.create(file.path(empty_dir, "empty.txt"))

  s <- startServer("127.0.0.1", randomPort(),
    list(staticPaths = list("/" = empty_dir))
  )
  on.exit(s$stop(), add = TRUE)

  h <- new_handle()
  handle_setheaders(h, "Range" = "bytes=0-10")
  r <- fetch(local_url("/empty.txt", s$getPort()), h)
  expect_identical(r$status_code, 200L)
  expect_equal(length(r$content), 0)
  expect_false("content-range" %in% names(parse_headers_list(r$headers)))
})


test_that("HEAD requests ignore Range", {
  s <- startServer("127.0.0.1", randomPort(),
    list(staticPaths = list("/" = staticPath(test_path("apps/content"))))
  )
  on.exit(s$stop())

  h <- new_handle(nobody = TRUE)
  handle_setheaders(h, "Range" = "bytes=0-10")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h, gzip = FALSE)
  expect_identical(r$status_code, 200L)
  expect_equal(length(r$content), 0)
  h_resp <- parse_headers_list(r$headers)
  expect_identical(
    as.integer(h_resp$`content-length`),
    as.integer(file.info(test_path("apps/content/mtcars.csv"))$size)
  )

  # The server must still be alive and serving requests normally afterwards.
  r2 <- fetch(local_url("/mtcars.csv", s$getPort()))
  expect_identical(r2$status_code, 200L)
})


test_that("A 304 (from If-Modified-Since) takes precedence over Range", {
  s <- startServer("127.0.0.1", randomPort(),
    list(staticPaths = list("/" = staticPath(test_path("apps/content"))))
  )
  on.exit(s$stop())

  file_mtime <- as.POSIXct(trunc(
    file.info(test_path("apps/content/mtcars.csv"))$mtime
  ))

  h <- new_handle()
  handle_setheaders(
    h,
    "If-Modified-Since" = http_date_string(file_mtime + 1),
    "Range" = "bytes=0-10"
  )
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 304L)
  expect_equal(length(r$content), 0)
  expect_false("content-range" %in% names(parse_headers_list(r$headers)))

  # The server must still be alive and serving requests normally afterwards.
  r2 <- fetch(local_url("/mtcars.csv", s$getPort()))
  expect_identical(r2$status_code, 200L)
})


test_that("Range responses aren't gzip-encoded", {
  s <- startServer("127.0.0.1", randomPort(),
    list(staticPaths = list("/" = staticPath(test_path("apps/content"))))
  )
  on.exit(s$stop())

  file_content <- raw_file_content(test_path("apps/content/mtcars.csv"))

  h <- new_handle()
  handle_setheaders(h, "Range" = "bytes=0-99")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h, gzip = TRUE)
  expect_identical(r$status_code, 206L)
  expect_false("content-encoding" %in% names(parse_headers_list(r$headers)))
  expect_identical(r$content, file_content[1:100])

  # A regular (non-Range) response can still be gzip-encoded.
  r2 <- fetch(local_url("/mtcars.csv", s$getPort()), gzip = TRUE)
  expect_identical(r2$status_code, 200L)
  expect_identical(
    parse_headers_list(r2$headers)$`content-encoding`,
    "gzip"
  )
})


test_that("Accept-Ranges is sent on 200/206 but not 304", {
  s <- startServer("127.0.0.1", randomPort(),
    list(staticPaths = list("/" = staticPath(test_path("apps/content"))))
  )
  on.exit(s$stop())

  r <- fetch(local_url("/mtcars.csv", s$getPort()))
  expect_identical(parse_headers_list(r$headers)$`accept-ranges`, "bytes")

  r <- fetch(local_url("/mtcars.csv", s$getPort()), new_handle(nobody = TRUE))
  expect_identical(parse_headers_list(r$headers)$`accept-ranges`, "bytes")

  h <- new_handle()
  handle_setheaders(h, "Range" = "bytes=0-10")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(parse_headers_list(r$headers)$`accept-ranges`, "bytes")

  file_mtime <- as.POSIXct(trunc(
    file.info(test_path("apps/content/mtcars.csv"))$mtime
  ))
  h2 <- new_handle()
  handle_setheaders(h2, "If-Modified-Since" = http_date_string(file_mtime + 1))
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h2)
  expect_identical(r$status_code, 304L)
  expect_false("accept-ranges" %in% names(parse_headers_list(r$headers)))
})


test_that("If-Range", {
  s <- startServer("127.0.0.1", randomPort(),
    list(staticPaths = list("/" = staticPath(test_path("apps/content"))))
  )
  on.exit(s$stop())

  file_content <- raw_file_content(test_path("apps/content/mtcars.csv"))

  r0 <- fetch(local_url("/mtcars.csv", s$getPort()))
  last_modified <- parse_headers_list(r0$headers)$`last-modified`

  # If-Range matches Last-Modified exactly: Range is honored.
  h <- new_handle()
  handle_setheaders(h, "If-Range" = last_modified, "Range" = "bytes=0-9")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 206L)
  expect_identical(r$content, file_content[1:10])

  # If-Range names a different date: Range is ignored, full file returned.
  handle_setheaders(
    h,
    "If-Range" = "Mon, 01 Jan 2000 00:00:00 GMT",
    "Range" = "bytes=0-9"
  )
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 200L)
  expect_identical(r$content, file_content)

  # If-Range looks like a strong entity tag: not supported, so ignored.
  handle_setheaders(h, "If-Range" = "\"abc\"", "Range" = "bytes=0-9")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 200L)
  expect_identical(r$content, file_content)

  # If-Range looks like a weak entity tag: likewise ignored.
  handle_setheaders(h, "If-Range" = "W/\"abc\"", "Range" = "bytes=0-9")
  r <- fetch(local_url("/mtcars.csv", s$getPort()), h)
  expect_identical(r$status_code, 200L)
  expect_identical(r$content, file_content)
})


test_that("A Range response never sends more bytes than Content-Length", {
  s <- startServer("127.0.0.1", randomPort(),
    list(staticPaths = list("/" = staticPath(test_path("apps/content"))))
  )
  on.exit(s$stop())

  file_content <- raw_file_content(test_path("apps/content/mtcars.csv"))
  file_size <- length(file_content)

  responses <- raw_http_requests(
    list(
      c(
        "GET /mtcars.csv HTTP/1.1",
        sprintf("Host: 127.0.0.1:%d", s$getPort()),
        "Range: bytes=0-99",
        "Connection: keep-alive"
      ),
      c(
        "GET /mtcars.csv HTTP/1.1",
        sprintf("Host: 127.0.0.1:%d", s$getPort()),
        "Connection: close"
      )
    ),
    "127.0.0.1",
    s$getPort()
  )

  r1 <- responses[[1]]
  expect_identical(r1$status_line, "HTTP/1.1 206 Partial Content")
  expect_identical(as.integer(r1$headers[["content-length"]]), 100L)
  expect_identical(r1$body, file_content[1:100])

  # If the server had written the whole file after a too-short Content-Length,
  # these bytes would've been consumed above, and the second response's
  # status line would instead be read from file content left on the wire.
  r2 <- responses[[2]]
  expect_identical(r2$status_line, "HTTP/1.1 200 OK")
  expect_identical(as.integer(r2$headers[["content-length"]]), file_size)
  expect_identical(r2$body, file_content)
})
