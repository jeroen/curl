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

test_that("multipart files refresh on reuse and preserve binary fields", {
  skip_if_not_installed("httpuv")
  skip_if_not_installed("webutils")

  tmp <- tempfile(fileext = ".txt")
  on.exit(unlink(tmp), add = TRUE)
  bytes <- as.raw(c(0, 1, 127, 0, 255))
  writeBin(bytes, tmp)
  h <- new_handle()
  handle_setform(h,
    binary = bytes,
    empty = form_data(raw(0), "text/plain"),
    original = form_file(tmp),
    renamed = form_file(tmp, "application/x-note", "custom.bin")
  )

  # Grow, then shrink the file without rebuilding the form.
  for (payload in list(c(bytes, bytes), bytes[1:2])) {
    writeBin(payload, tmp)
    res <- curl_echo(h)
    parts <- webutils::parse_http(res$body, res$content_type)
    expect_identical(parts$binary$value, bytes)
    expect_identical(parts$empty$value, raw(0))
    expect_identical(parts$empty$content_type, "text/plain")
    expect_identical(parts$original$filename, basename(tmp))
    expect_identical(parts$original$value, payload)
    expect_identical(parts$renamed$filename, "custom.bin")
    expect_identical(parts$renamed$content_type, "application/x-note")
    expect_identical(parts$renamed$value, payload)
  }

  unlink(tmp)
  expect_error(curl_echo(h), class = "curl_error_read_error")
  handle_setopt(h, httpget = TRUE)
  expect_identical(curl_echo(h)$method, "GET")

  handle_setform(h, replaced = "ok")
  res <- curl_echo(h)
  expect_identical(names(webutils::parse_http(res$body, res$content_type)), "replaced")
  handle_setform(h)
  res <- curl_echo(h)
  expect_identical(res$method, "POST")
  expect_length(res$body, 0L)
  handle_reset(h)
  expect_identical(curl_echo(h)$method, "GET")
})

test_that("queued uploads use the file size at first transfer", {
  skip_if_not_installed("jsonlite")
  tmp <- tempfile()
  on.exit(unlink(tmp), add = TRUE)
  writeBin(charToRaw("12345"), tmp)
  h <- new_handle(url = httpbin("post"))
  handle_setform(h, upload = form_file(tmp))
  pool <- new_pool()
  for (payload in c("1234567890", "ab")) {
    result <- NULL
    multi_add(h, done = function(res) result <<- res, pool = pool)
    writeBin(charToRaw(payload), tmp)
    multi_run(pool = pool)
    expect_identical(jsonlite::fromJSON(rawToChar(result$content))$files$upload, payload)
  }
})

test_that("a missing upload fails without blocking a replacement body", {
  tmp <- tempfile()
  writeLines("upload", tmp)
  h <- new_handle(url = httpbin("post"))
  other <- new_handle(url = httpbin("post"))
  handle_setform(h, upload = form_file(tmp))
  handle_setform(other, upload = form_file(tmp))
  handle_setopt(other, postfields = "test")

  pool <- new_pool()
  error <- NULL
  multi_add(h, fail = function(err) error <<- err, pool = pool)
  multi_add(other, pool = pool)
  unlink(tmp)
  expect_identical(multi_run(pool = pool), list(success = 1L, error = 1L, pending = 0L))
  expect_s3_class(error, "curl_error_read_error")
})

test_that("missing uploads respect blocking and nonblocking opens", {
  tmp <- tempfile()
  writeLines("upload", tmp)
  h <- new_handle()
  handle_setform(h, upload = form_file(tmp))
  unlink(tmp)
  con <- curl(httpbin("post"), handle = h)
  on.exit(close(con))
  expect_warning(expect_error(open(con, "rb")), "Failed to open")
  open(con, "rbfs", blocking = FALSE)
  expect_error(curl_ready(con), class = "curl_error_read_error")
})
