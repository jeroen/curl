test_that("callbacks are protected", {
  calls <- 0L
  progress <- function(down, up) {
    calls <<- calls + 1L
    TRUE
  }
  h <- new_handle(progressfunction = progress, noprogress = FALSE)
  rm(progress)
  gc()
  res <- curl_fetch_memory("https://cloud.r-project.org/web/packages/curl/curl.pdf", handle = h)
  expect_equal(res$status, 200)
  expect_gt(calls, 0L)
  expect_equal(total_handles(), 1L)
  handle_setopt(h, progressfunction = NULL)
  previous <- calls
  curl_fetch_memory(httpbin("get"), handle = h)
  expect_identical(calls, previous)
  rm(h)
  gc()
  expect_equal(total_handles(), 0L)
})
