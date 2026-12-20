// Cupria bridge to Project Nayuki's QR Code generator (vendored, MIT; see qrcodegen.h).
// Upstream: https://github.com/nayuki/QR-Code-generator, commit 9a217d443937f60cc56c1458c39a211d7f2d3af5
#pragma once
#include "qrcodegen.h"

// qrcodegen_BUFFER_LEN_MAX is a function-like macro chain that Swift cannot import.
static const size_t cqr_buffer_len_max = qrcodegen_BUFFER_LEN_MAX;
