// Cupria bridge to stb_image (vendored; public domain or MIT, see stb_image.h).
// Upstream: https://github.com/nothings/stb, commit 21866938dc8288aec83f31bb02e655a0d3847cd7
#pragma once

/// Decodes a PNG, JPEG, BMP or GIF (first frame) held in memory into 8-bit RGBA, row 0 at the
/// top. Returns NULL when the data is not a supported image; free the result with cimage_free.
unsigned char *cimage_decode_rgba(const unsigned char *data, int length, int *width, int *height);
void cimage_free(unsigned char *pixels);
