#include <Rinternals.h>

#include <curl/curl.h>
#include <curl/easy.h>
#include <string.h>
#include <stdlib.h>

#define make_string(x) x != NULL ? Rf_mkString(x) : Rf_ScalarString(NA_STRING)
#define get_string(x) CHAR(STRING_ELT(x, 0))
#define len_string(x) Rf_length(STRING_ELT(x, 0))
#define assert(x) assert_message(x, NULL)


//RHEL-9 has curl 7.76.1
#if CURL_AT_LEAST_VERSION(7,80,0)
#define HAS_CURL_PARSER_STRERROR 1
#endif

typedef struct {
  unsigned char *buf;
  size_t size;
} memory;

typedef struct {
  SEXP multiptr;
  SEXP handles;
  CURLM *m;
} multiref;

typedef struct {
  multiref *mref;
  struct refnode *node;
  memory content;
  SEXP complete;
  SEXP error;
  SEXP data;
  int started;
} async;

typedef struct form_file_node {
  curl_mimepart *part;
  char *path;
  char *filename;
  char *content_type;
  struct form_file_node *next;
} form_file_node;

typedef struct {
  SEXP handleptr;
  CURL *handle;
  curl_mime *form;
  form_file_node *form_files;
  struct curl_slist *headers;
  struct curl_slist *custom;
  char errbuf[CURL_ERROR_SIZE];
  memory resheaders;
  async async;
  int refCount;
  int locked;
} reference;

CURL* get_handle(SEXP ptr);
reference* get_ref(SEXP ptr);
CURLM* get_connection_curlm(SEXP ptr);
void raise_libcurl_error(CURLcode res, reference *ref, SEXP error_cb);
void assert_status(CURLcode res, reference *ref);
void assert_message(CURLcode res, const char *str);
void massert(CURLMcode res);
SEXP slist_to_vec(struct curl_slist *slist);
struct curl_slist* vec_to_slist(SEXP vec);
curl_mime* make_form(CURL *handle, SEXP form, form_file_node **out_files);
void set_form(reference *ref, curl_mime *newform, form_file_node *newfiles);
void free_form_files(form_file_node *files);
CURLcode refresh_form_files(reference *ref);
void reset_resheaders(reference *ref);
void reset_errbuf(reference *ref);
void clean_handle(reference *ref);
size_t push_disk(void* contents, size_t sz, size_t nmemb, FILE *ctx);
size_t append_buffer(void *contents, size_t sz, size_t nmemb, void *ctx);
size_t data_callback(void * data, size_t sz, size_t nmemb, SEXP fun);
CURLcode curl_perform_with_interrupt(CURL *handle);
int pending_interrupt(void);
SEXP make_handle_response(reference *ref);

/* reflist.c */
SEXP reflist_init(void);
SEXP reflist_add(SEXP x, SEXP target);
SEXP reflist_remove(SEXP x, SEXP target);

/* Workaround for CRAN using outdated MacOS11 SDK */
#if defined(__APPLE__) && defined(ENABLE_MACOS_POLYFILL) && !CURL_AT_LEAST_VERSION(7,81,0)
#include "macos-polyfill.h"
#endif
