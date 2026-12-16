test_that("roundtrip large data", {
  skip_if_not_installed('httpuv')
  skip_if_not_installed('webutils')
  bindata <- serialize(rnorm(1e5), NULL)
  input_url <- 'https://fakeserver.org:99/my/endpoint'
  handle <- curl::new_handle(url = input_url)
  handle_setheaders(handle, 'Foobar' = 'testtest')
  curl::handle_setform(handle, data =  curl::form_data(bindata, "application/octet-stream"))
  formdata <- curl::curl_echo(handle = handle)
  expect_identical(formdata$url, input_url)
  expect_identical(formdata$path, '/my/endpoint')
  expect_identical(formdata$method, 'POST')
  expect_identical(formdata$headers[['foobar']], 'testtest')
  expect_identical(formdata$headers[['host']], "fakeserver.org:99")
  out <- webutils::parse_http(formdata$body, formdata$content_type)
  expect_identical(out$data$value, bindata)
})

test_that("multipart form fields, files, and handle reuse", {
  skip_if_not_installed("httpuv")
  skip_if_not_installed("webutils")

  nul_bytes <- as.raw(c(0x00, 0x01, 0x7f, 0x00, 0xff))
  tmp <- tempfile(fileext = ".txt")
  on.exit(unlink(tmp), add = TRUE)
  writeBin(nul_bytes, tmp)

  h <- new_handle(url = "http://example.com/post")
  handle_setform(h,
    text = "hello",
    raw_nul = nul_bytes,
    empty_str = "",
    empty_raw = raw(0),
    typed_data = form_data(nul_bytes, "application/x-bin"),
    empty_typed = form_data(raw(0), "text/plain"),
    file_default = form_file(tmp),
    file_custom = form_file(
      tmp,
      type = "application/x-note",
      name = "custom.bin"
    )
  )

  res1 <- curl_echo(h)
  expect_identical(res1$method, "POST")
  expect_match(res1$content_type, "^multipart/form-data")
  parts1 <- webutils::parse_http(res1$body, res1$content_type)
  expect_identical(rawToChar(parts1$text$value), "hello")
  expect_identical(parts1$raw_nul$value, nul_bytes)
  expect_identical(parts1$empty_str$value, raw(0))
  expect_identical(parts1$empty_raw$value, raw(0))
  expect_identical(parts1$typed_data$value, nul_bytes)
  expect_identical(parts1$typed_data$content_type, "application/x-bin")
  expect_identical(parts1$empty_typed$value, raw(0))
  expect_identical(parts1$empty_typed$content_type, "text/plain")
  expect_identical(parts1$file_default$filename, basename(tmp))
  expect_identical(parts1$file_default$value, nul_bytes)
  expect_identical(parts1$file_custom$filename, "custom.bin")
  expect_identical(parts1$file_custom$content_type, "application/x-note")
  expect_identical(parts1$file_custom$value, nul_bytes)

  # Reuse same handle without resetting form (rewinds file and data parts)
  handle_setopt(h, url = "http://example.com/post")
  res2 <- curl_echo(h)
  parts2 <- webutils::parse_http(res2$body, res2$content_type)
  expect_identical(parts2$file_custom$value, nul_bytes)
  expect_identical(parts2$raw_nul$value, nul_bytes)

  # Replace form on existing handle
  handle_setopt(h, url = "http://example.com/post")
  handle_setform(h, replaced = "ok")
  res3 <- curl_echo(h)
  parts3 <- webutils::parse_http(res3$body, res3$content_type)
  expect_identical(names(parts3), "replaced")
  expect_identical(rawToChar(parts3$replaced$value), "ok")

  # Empty form clears multipart state and sends empty POST
  handle_setopt(h, url = "http://example.com/post")
  handle_setform(h)
  res4 <- curl_echo(h)
  expect_identical(res4$method, "POST")
  expect_length(res4$body, 0L)

  # Reset restores default GET behavior
  handle_reset(h)
  handle_setopt(h, url = "http://example.com/get")
  res5 <- curl_echo(h)
  expect_identical(res5$method, "GET")
})

test_that("form_file handles file size changes, custom names, and missing files", {
  skip_if_not_installed("httpuv")
  skip_if_not_installed("webutils")

  tmp <- tempfile(fileext = ".bin")
  on.exit(unlink(tmp), add = TRUE)
  writeBin(as.raw(1:5), tmp)

  h <- new_handle(url = "http://example.com/post")
  handle_setform(h, upload = form_file(tmp, type = "application/x-test", name = "renamed.bin"))

  # Grow file after handle_setform() and before transfer
  grown <- as.raw(1:10)
  writeBin(grown, tmp)
  handle_setopt(h, url = "http://example.com/post")
  res_grow <- curl_echo(h)
  parts_grow <- webutils::parse_http(res_grow$body, res_grow$content_type)
  expect_identical(parts_grow$upload$value, grown)
  expect_identical(parts_grow$upload$filename, "renamed.bin")
  expect_identical(parts_grow$upload$content_type, "application/x-test")

  # Shrink file after handle_setform() and before transfer
  shrunk <- as.raw(c(0x41, 0x42))
  writeBin(shrunk, tmp)
  handle_setopt(h, url = "http://example.com/post")
  res_shrink <- curl_echo(h)
  parts_shrink <- webutils::parse_http(res_shrink$body, res_shrink$content_type)
  expect_identical(parts_shrink$upload$value, shrunk)
  expect_identical(parts_shrink$upload$filename, "renamed.bin")
  expect_identical(parts_shrink$upload$content_type, "application/x-test")

  # Unlink before transfer raises curl_error_read_error
  unlink(tmp)
  handle_setopt(h, url = "http://example.com/post")
  expect_error(curl_echo(h), class = "curl_error_read_error")

  # Switching the request body must stop consulting the old file.
  handle_setopt(h, httpget = TRUE)
  expect_identical(curl_echo(h)$method, "GET")

  # Bytes-encoded custom filename works without error
  writeBin(shrunk, tmp)
  raw_name <- "custom_bytes.bin"
  Encoding(raw_name) <- "bytes"
  h2 <- new_handle(url = "http://example.com/post")
  handle_setform(h2, upload = form_file(tmp, name = raw_name))
  res_bytes <- curl_echo(h2)
  parts_bytes <- webutils::parse_http(res_bytes$body, res_bytes$content_type)
  expect_identical(parts_bytes$upload$filename, "custom_bytes.bin")
  expect_identical(parts_bytes$upload$value, shrunk)
})

test_that("progressfunction callback and NULL reset work without deprecation", {
  calls <- 0L
  h <- new_handle(
    url = httpbin("post"),
    noprogress = FALSE,
    progressfunction = function(down, up) {
      calls <<- calls + 1L
      TRUE
    }
  )
  handle_setform(h, data = "ok")
  res <- curl_fetch_memory(httpbin("post"), handle = h)
  expect_identical(res$status_code, 200L)
  expect_gt(calls, 0L)

  prev <- calls
  handle_setopt(h, progressfunction = NULL, noprogress = TRUE)
  res2 <- curl_fetch_memory(httpbin("post"), handle = h)
  expect_identical(res2$status_code, 200L)
  expect_identical(calls, prev)
})

test_that("queued multi_add refreshes form_file sizes before multi_run", {
  skip_if_not_installed("jsonlite")

  f_grow <- tempfile(fileext = ".bin")
  f_shrink <- tempfile(fileext = ".bin")
  on.exit(unlink(c(f_grow, f_shrink)), add = TRUE)
  writeBin(charToRaw("12345"), f_grow)
  writeBin(charToRaw("12345"), f_shrink)

  h_grow <- new_handle(url = httpbin("post"))
  handle_setform(
    h_grow,
    upload = form_file(f_grow, type = "application/x-probe", name = "queued.bin")
  )
  h_shrink <- new_handle(url = httpbin("post"))
  handle_setform(
    h_shrink,
    upload = form_file(f_shrink, type = "application/x-probe", name = "queued.bin")
  )

  results <- list()
  pool <- new_pool()
  multi_add(
    h_grow,
    done = function(res) results$grow <<- res,
    fail = function(err) stop(err),
    pool = pool
  )
  multi_add(
    h_shrink,
    done = function(res) results$shrink <<- res,
    fail = function(err) stop(err),
    pool = pool
  )

  # Modify files after multi_add() and before multi_run()
  writeBin(charToRaw("1234567890"), f_grow)
  writeBin(charToRaw("ab"), f_shrink)

  out <- multi_run(pool = pool)
  expect_identical(out$success, 2L)
  expect_identical(out$error, 0L)
  expect_identical(out$pending, 0L)
  expect_identical(results$grow$status_code, 200L)
  expect_identical(results$shrink$status_code, 200L)

  body_grow <- jsonlite::fromJSON(rawToChar(results$grow$content))
  body_shrink <- jsonlite::fromJSON(rawToChar(results$shrink$content))
  expect_identical(body_grow$files$upload, "1234567890")
  expect_identical(body_shrink$files$upload, "ab")
})

test_that("queued multi_add raises error callback when form_file is missing", {
  skip_if_not_installed("httpuv")

  tmp <- tempfile(fileext = ".bin")
  on.exit(unlink(tmp), add = TRUE)
  writeBin(charToRaw("12345"), tmp)

  h <- new_handle(url = httpbin("post"))
  handle_setform(h, upload = form_file(tmp))

  pool <- new_pool()
  err_obj <- NULL
  multi_add(
    h,
    done = function(res) stop("unexpected success"),
    fail = function(err) err_obj <<- err,
    pool = pool
  )

  other <- new_handle(url = httpbin("post"))
  handle_setform(other, upload = form_file(tmp))
  handle_setopt(other, postfields = "test")
  multi_add(other, pool = pool)

  unlink(tmp)
  out <- multi_run(pool = pool)
  expect_identical(out$success, 1L)
  expect_identical(out$error, 1L)
  expect_identical(out$pending, 0L)
  expect_s3_class(err_obj, "curl_error_read_error")
})

test_that("a missing form file fails on first poll of a nonblocking connection", {
  tmp <- tempfile()
  writeLines("upload", tmp)
  h <- new_handle()
  handle_setform(h, upload = form_file(tmp))
  unlink(tmp)
  con <- curl(httpbin("post"), "rbfs", handle = h)
  on.exit(close(con))
  expect_error(curl_ready(con), class = "curl_error_read_error")
})
