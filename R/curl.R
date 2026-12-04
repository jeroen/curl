#' Curl connection interface
#'
#' Drop-in replacement for base [url()] that supports https, ftps,
#' gzip, deflate, etc. Default behavior is identical to [url()], but
#' request can be fully configured by passing a custom [handle()].
#'
#' As of version 2.3 curl connections support `open(con, blocking = FALSE)`.
#' In this case `readBin` and `readLines` will return immediately with data
#' that is available without waiting. For such non-blocking connections the caller
#' needs to call [isIncomplete()] to check if the download has completed
#' yet.
#'
#' To also avoid blocking while waiting for response headers, include `"s"` in
#' the open mode (e.g. `open(con, "rbfs", blocking = FALSE)`), then call
#' `curl_ready(con)` together with [multi_fdset()] until it returns `TRUE`
#' (indicating that the final response headers or body data have arrived, or
#' the transfer has finished). Each call to `curl_ready()` performs a single
#' non-blocking step of the transfer. Note that [multi_fdset()] may return no
#' file descriptors (e.g. right after opening, or during DNS resolution), so
#' an event loop should also call `curl_ready()` when `fds$timeout` expires.
#' Once it returns `TRUE`, use [readBin()] to read the body. HTTP errors are
#' not raised in this mode; check the status code with [handle_data()].
#'
#' @useDynLib curl R_curl_connection
#' @export
#' @param url character string. See examples.
#' @param open character string. How to open the connection if it should be opened
#'   initially. Currently only "r" and "rb" are supported.
#' @param handle a curl handle object
#' @examples \dontrun{
#' con <- curl("https://hb.cran.dev/get")
#' readLines(con)
#'
#' # Auto-opened connections can be recycled
#' open(con, "rb")
#' bin <- readBin(con, raw(), 999)
#' close(con)
#' rawToChar(bin)
#'
#' # HTTP error
#' curl("https://hb.cran.dev/status/418", "r")
#'
#' # Follow redirects
#' readLines(curl("https://hb.cran.dev/redirect/3"))
#'
#' # Error after redirect
#' curl("https://hb.cran.dev/redirect-to?url=https://hb.cran.dev/status/418", "r")
#'
#' # Auto decompress Accept-Encoding: gzip / deflate (rfc2616 #14.3)
#' readLines(curl("https://hb.cran.dev/gzip"))
#' readLines(curl("https://hb.cran.dev/deflate"))
#'
#' # Binary support
#' buf <- readBin(curl("https://hb.cran.dev/bytes/98765", "rb"), raw(), 1e5)
#' length(buf)
#'
#' # Read file from disk
#' test <- paste0("file://", system.file("DESCRIPTION"))
#' readLines(curl(test))
#'
#' # Other protocols
#' read.csv(curl("ftp://cran.r-project.org/pub/R/CRAN_mirrors.csv"))
#' readLines(curl("ftps://test.rebex.net:990/readme.txt"))
#' readLines(curl("gopher://quux.org/1"))
#'
#' # Streaming data
#' con <- curl("http://jeroen.github.io/data/diamonds.json", "r")
#' while(length(x <- readLines(con, n = 5))){
#'   print(x)
#' }
#'
#' # Stream large dataset over https with gzip
#' library(jsonlite)
#' con <- gzcon(curl("https://jeroen.github.io/data/nycflights13.json.gz"))
#' nycflights <- stream_in(con)
#' }
#'
curl <- function(url = "https://hb.cran.dev/get", open = "", handle = new_handle()){
  curl_connection(url, open, handle)
}

#' @rdname curl
#' @param con a curl connection opened with `open(con, "rbfs", blocking = FALSE)`.
#' @examples
#' \dontrun{
#' # Wait for response headers on the 'later' event loop
#' h <- new_handle()
#' con <- curl("https://hb.cran.dev/delay/2", handle = h)
#' open(con, "rbfs", blocking = FALSE)
#' wait_for_headers <- function(...) {
#'   if (curl_ready(con)) {
#'     print(handle_data(h)$status_code)
#'   } else {
#'     fds <- multi_fdset(con)
#'     later::later_fd(wait_for_headers, readfds = fds$reads,
#'       writefds = fds$writes, exceptfds = fds$exceptions,
#'       timeout = max(fds$timeout, 0) / 1000)
#'   }
#' }
#' wait_for_headers()
#' }
#' @useDynLib curl R_curl_ready
#' @export
curl_ready <- function(con){
  .Call(R_curl_ready, con)
}

# 'stream' currently only used for non-blocking connections to prevent
# busy looping in curl_fetch_stream()
curl_connection <- function(url, mode, handle, partial = FALSE){
  con <- .Call(R_curl_connection, url, handle, partial)
  if(!identical(mode, "")){
    withCallingHandlers(open(con, open = mode), error = function(err) {
      close(con)
    })
  }
  return(con)
}
