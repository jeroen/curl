#include "curl-common.h"

typedef struct {
  curl_mime *mime;
  form_file_node *files;
} form_bundle;

static void fin_form_bundle(SEXP ptr){
  form_bundle *b = (form_bundle*) R_ExternalPtrAddr(ptr);
  if(b){
    R_ClearExternalPtr(ptr);
    if(b->files)
      free_form_files(b->files);
    if(b->mime)
      curl_mime_free(b->mime);
    free(b);
  }
}

static void mime_check(CURLcode res, SEXP guard){
  if(res != CURLE_OK){
    fin_form_bundle(guard);
    UNPROTECT(2);
    assert(res);
  }
}

static char* dup_cstr(const char *src, SEXP guard){
  if(!src)
    return NULL;
  size_t len = strlen(src) + 1;
  char *copy = malloc(len);
  if(!copy){
    fin_form_bundle(guard);
    UNPROTECT(2);
    Rf_error("Out of memory.");
  }
  memcpy(copy, src, len);
  return copy;
}

static void add_form_file(form_file_node ***tail,
                          curl_mimepart *part, const char *path,
                          const char *file_name, const char *content_type,
                          SEXP guard){
  form_file_node *node = calloc(1, sizeof(form_file_node));
  if(!node){
    fin_form_bundle(guard);
    UNPROTECT(2);
    Rf_error("Out of memory.");
  }
  node->part = part;
  **tail = node;
  *tail = &node->next;
  node->path = dup_cstr(path, guard);
  if(file_name)
    node->filename = dup_cstr(file_name, guard);
  if(content_type)
    node->content_type = dup_cstr(content_type, guard);
}

curl_mime* make_form(CURL *handle, SEXP form, form_file_node **out_files){
  *out_files = NULL;
  if(Rf_length(form) == 0)
    return NULL;
  SEXP ln = PROTECT(Rf_getAttrib(form, R_NamesSymbol));
  if(!Rf_isString(ln) || Rf_length(ln) != Rf_length(form)){
    UNPROTECT(1);
    Rf_error("All form parameters must be named.");
  }
  SEXP guard = PROTECT(R_MakeExternalPtr(NULL, R_NilValue, R_NilValue));
  R_RegisterCFinalizerEx(guard, fin_form_bundle, FALSE);
  form_bundle *bundle = calloc(1, sizeof(form_bundle));
  if(!bundle){
    UNPROTECT(2);
    Rf_error("Out of memory.");
  }
  R_SetExternalPtrAddr(guard, bundle);
  curl_mime *mime = curl_mime_init(handle);
  if(!mime){
    fin_form_bundle(guard);
    UNPROTECT(2);
    Rf_error("Failed to create curl_mime handle.");
  }
  bundle->mime = mime;
  form_file_node **tail = &bundle->files;

  for(int i = 0; i < Rf_length(form); i++){
    const char *name = Rf_translateCharUTF8(STRING_ELT(ln, i));
    SEXP val = VECTOR_ELT(form, i);
    curl_mimepart *part = curl_mime_addpart(mime);
    if(!part){
      fin_form_bundle(guard);
      UNPROTECT(2);
      Rf_error("Failed to create curl_mimepart.");
    }
    mime_check(curl_mime_name(part, name), guard);
    if(TYPEOF(val) == RAWSXP){
      size_t datalen = (size_t) Rf_xlength(val);
      const char *data = datalen > 0 ? (const char *) RAW(val) : "";
      mime_check(curl_mime_data(part, data, datalen), guard);
    } else if(Rf_isVector(val) && Rf_length(val)){
      if(Rf_isString(VECTOR_ELT(val, 0))){
        //assume a form_file upload
        const char *path = CHAR(Rf_asChar(VECTOR_ELT(val, 0)));
        CURLcode res = curl_mime_filedata(part, path);
        if(res != CURLE_OK && res != CURLE_READ_ERROR)
          mime_check(res, guard);
        const char *content_type = NULL;
        if(Rf_length(val) >= 2 && Rf_isString(VECTOR_ELT(val, 1))){
          content_type = CHAR(Rf_asChar(VECTOR_ELT(val, 1)));
          mime_check(curl_mime_type(part, content_type), guard);
        }
        const char *file_name = NULL;
        if(Rf_length(val) >= 3 && Rf_isString(VECTOR_ELT(val, 2))){
          file_name = CHAR(Rf_asChar(VECTOR_ELT(val, 2)));
          mime_check(curl_mime_filename(part, file_name), guard);
        }
        add_form_file(&tail, part, path, file_name, content_type, guard);
      } else {
        //assume a form_value upload
        SEXP rawval = VECTOR_ELT(val, 0);
        size_t datalen = (size_t) Rf_xlength(rawval);
        const char *data = datalen > 0 ? (const char *) RAW(rawval) : "";
        mime_check(curl_mime_data(part, data, datalen), guard);
        if(Rf_length(val) >= 2 && Rf_isString(VECTOR_ELT(val, 1))){
          const char *content_type = CHAR(Rf_asChar(VECTOR_ELT(val, 1)));
          mime_check(curl_mime_type(part, content_type), guard);
        }
      }
    } else {
      fin_form_bundle(guard);
      UNPROTECT(2);
      Rf_error("form value %s not supported", name);
    }
  }
  R_ClearExternalPtr(guard);
  *out_files = bundle->files;
  curl_mime *res = bundle->mime;
  free(bundle);
  UNPROTECT(2);
  return res;
}
