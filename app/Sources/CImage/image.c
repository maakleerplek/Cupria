// Decoding only, from memory only: no file access, no HDR, only the formats Cupria imports.
#define STB_IMAGE_IMPLEMENTATION
#define STBI_NO_STDIO
#define STBI_NO_LINEAR
#define STBI_NO_HDR
#define STBI_ONLY_PNG
#define STBI_ONLY_JPEG
#define STBI_ONLY_BMP
#define STBI_ONLY_GIF
// Bounds memory for hostile files; Cupria scales artwork down to 256 px anyway.
#define STBI_MAX_DIMENSIONS 16384
#include "stb_image.h"
#include "CImage.h"

unsigned char *cimage_decode_rgba(const unsigned char *data, int length, int *width, int *height) {
  int channels = 0;
  return stbi_load_from_memory(data, length, width, height, &channels, 4);
}

void cimage_free(unsigned char *pixels) { stbi_image_free(pixels); }
