#ifndef FILEDATASOURCE_H
#define FILEDATASOURCE_H

#include "uvutil.h"


// Status codes for FileDataSource::initialize().
enum FileDataSourceResult {
  FDS_OK = 0,     // Initialization worked
  FDS_NOT_EXIST,    // File did not exist
  FDS_ISDIR,      // File is a directory
  FDS_ERROR       // Other error
};


class FileDataSource : public DataSource {
#ifdef _WIN32
  HANDLE _hFile;
  uint64_t _payloadSize;
  uint64_t _bytesRemaining;
  LARGE_INTEGER _fsize;
#else
  int _fd;
  off_t _payloadSize;
  off_t _bytesRemaining;
  off_t _fsize;
#endif
  std::string _lastErrorMessage;

public:
  FileDataSource() {}

  ~FileDataSource() {
    close();
  }

  FileDataSourceResult initialize(const std::string& path, bool owned);
  // Total size of the data this source will actually send, in bytes: the
  // whole file, unless setRange() has narrowed it to a byte range.
  uint64_t size() const;
  // Total size of the underlying file, in bytes, regardless of any range
  // that's been set.
  uint64_t fileSize() const;
  // Restricts subsequent getData() calls to the inclusive byte range
  // [start, end] of the file. Returns false (and leaves the source
  // untouched) if the range doesn't fit within the file.
  bool setRange(uint64_t start, uint64_t end);
  uv_buf_t getData(size_t bytesDesired);
  void freeData(uv_buf_t buffer);
  // Get the mtime of the file. If there's an error, return 0.
  time_t getMtime();
  void close();
  std::string lastErrorMessage() const;
};

#endif // FILEDATASOURCE_H
