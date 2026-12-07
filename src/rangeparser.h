#ifndef RANGEPARSER_H
#define RANGEPARSER_H

#include <string>
#include <cstdint>

// The outcome of parsing an HTTP `Range` header, per RFC 9110 14.2 and
// 14.1.2.
enum class RangeStatus {
  // The header was absent, used a unit we don't support, named more than one
  // range, or was otherwise malformed. RFC 9110 14.2 permits (but does not
  // require) a server to ignore a Range header it can't satisfy and serve
  // the full representation instead, which is what httpuv does.
  Ignore,
  // The header named a single byte range, but one that the representation
  // (of the given size) can't satisfy, e.g. a first-byte-pos at or beyond
  // the end of the representation, or a zero-length suffix.
  Unsatisfiable,
  // The header named a single, satisfiable byte range. `start` and `end` are
  // both inclusive and are within `[0, size - 1]` of the representation the
  // header was parsed against.
  Satisfiable
};

struct RangeResult {
  RangeStatus status;
  uint64_t start;
  uint64_t end;
};

// Parses a `Range` header value against a representation of the given size.
// Only the single-range forms of RFC 9110 14.1.2 are understood:
// `bytes=<first>-<last>`, `bytes=<first>-` and `bytes=-<suffix-length>`. A
// zero-length representation (`size == 0`) can never satisfy a range, so any
// Range header is ignored in that case.
RangeResult parseRangeHeader(const std::string& rangeHeader, uint64_t size);

#endif // RANGEPARSER_H
