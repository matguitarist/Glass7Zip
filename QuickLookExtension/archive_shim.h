#ifndef archive_shim_h
#define archive_shim_h

#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <time.h>

/// Minimal hand-written subset of libarchive's public C API. The macOS SDK
/// ships libarchive.tbd for linking but not its headers, so the stable,
/// long-unchanged function signatures are declared here directly.

#define SHIM_ARCHIVE_EOF 1
#define SHIM_ARCHIVE_OK 0
#define SHIM_ARCHIVE_WARN (-20)

struct archive;
struct archive_entry;

struct archive *archive_read_new(void);
int archive_read_support_format_all(struct archive *);
int archive_read_support_filter_all(struct archive *);
int archive_read_open_filename(struct archive *, const char *_filename, size_t _block_size);
int archive_read_next_header(struct archive *, struct archive_entry **);
int archive_read_data_skip(struct archive *);
int archive_read_close(struct archive *);
int archive_read_free(struct archive *);
const char *archive_error_string(struct archive *);

const char *archive_entry_pathname(struct archive_entry *);
const char *archive_entry_pathname_utf8(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);
int archive_entry_size_is_set(struct archive_entry *);
time_t archive_entry_mtime(struct archive_entry *);
mode_t archive_entry_filetype(struct archive_entry *);

#endif
