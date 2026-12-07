#include "rangeparser.h"
#include <cctype>
#include <limits>

static bool parseDigits(const std::string& s, uint64_t* out, bool* overflowed);

RangeResult parseRangeHeader(const std::string& rangeHeader, uint64_t size) {
  const RangeResult ignore = { RangeStatus::Ignore, 0, 0 };

  // A Range header can never be satisfied against an empty representation,
  // so there's no point parsing it.
  if (size == 0) {
    return ignore;
  }

  // The range-unit is case-insensitive (RFC 9110 14.1), but we only
  // recognize "bytes".
  const std::string prefix = "bytes=";
  if (rangeHeader.size() <= prefix.size()) {
    return ignore;
  }
  for (size_t i = 0; i < prefix.size(); i++) {
    if (tolower(static_cast<unsigned char>(rangeHeader[i])) != prefix[i]) {
      return ignore;
    }
  }
  std::string spec = rangeHeader.substr(prefix.size());

  // A comma means this is a multi-range request, which we don't support.
  if (spec.find(',') != std::string::npos) {
    return ignore;
  }

  size_t dash = spec.find('-');
  if (dash == std::string::npos) {
    return ignore;
  }

  std::string firstPart = spec.substr(0, dash);
  std::string lastPart = spec.substr(dash + 1);

  if (firstPart.empty()) {
    // suffix-length form: bytes=-N, meaning "the last N bytes".
    if (lastPart.empty()) {
      return ignore;
    }
    uint64_t suffixLength;
    bool overflowed;
    if (!parseDigits(lastPart, &suffixLength, &overflowed)) {
      return ignore;
    }
    if (!overflowed && suffixLength == 0) {
      // RFC 9110 14.1.2: a suffix-length of 0 is a valid range-spec, but it
      // doesn't select any bytes, so it's unsatisfiable.
      return { RangeStatus::Unsatisfiable, 0, 0 };
    }
    if (overflowed || suffixLength >= size) {
      // A suffix longer than the representation just selects the whole
      // thing.
      return { RangeStatus::Satisfiable, 0, size - 1 };
    }
    return { RangeStatus::Satisfiable, size - suffixLength, size - 1 };
  }

  uint64_t start;
  bool startOverflowed;
  if (!parseDigits(firstPart, &start, &startOverflowed)) {
    return ignore;
  }
  if (startOverflowed || start >= size) {
    return { RangeStatus::Unsatisfiable, 0, 0 };
  }

  uint64_t end = size - 1;
  if (!lastPart.empty()) {
    uint64_t parsedEnd;
    bool endOverflowed;
    if (!parseDigits(lastPart, &parsedEnd, &endOverflowed)) {
      return ignore;
    }
    if (!endOverflowed) {
      if (parsedEnd < start) {
        return ignore;
      }
      // A last-byte-pos beyond the end of the representation is clamped to
      // the last byte, rather than being an error (RFC 9110 14.1.2).
      if (parsedEnd < size) {
        end = parsedEnd;
      }
    }
    // If it overflowed, it's necessarily >= size, so `end` keeps its default
    // of `size - 1` above.
  }

  return { RangeStatus::Satisfiable, start, end };
}

// Parses a strict digit-only (no sign, no whitespace) unsigned integer. This
// is stricter than strtoull(), which also accepts leading whitespace and a
// sign. Returns false if `s` is empty or contains any non-digit character.
// On success, `*overflowed` is set to true if the value is too large to fit
// in a uint64_t, in which case `*out` is left unset.
static bool parseDigits(const std::string& s, uint64_t* out, bool* overflowed) {
  if (s.empty()) {
    return false;
  }

  uint64_t value = 0;
  *overflowed = false;
  for (size_t i = 0; i < s.size(); i++) {
    char c = s[i];
    if (c < '0' || c > '9') {
      return false;
    }
    if (*overflowed) {
      // Keep scanning (to finish validating that the rest are digits), but
      // stop accumulating into `value`.
      continue;
    }
    uint64_t digit = static_cast<uint64_t>(c - '0');
    if (value > (std::numeric_limits<uint64_t>::max() - digit) / 10) {
      *overflowed = true;
    } else {
      value = value * 10 + digit;
    }
  }

  *out = value;
  return true;
}
