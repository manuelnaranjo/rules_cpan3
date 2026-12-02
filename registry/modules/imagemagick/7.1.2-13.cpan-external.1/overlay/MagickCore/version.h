/*
 * Generated MagickCore/version.h for Bazel build of ImageMagick 7.1.2-13
 */
#ifndef _MAGICKCORE_VERSION_H
#define _MAGICKCORE_VERSION_H

#if defined(__cplusplus) || defined(c_plusplus)
extern "C" {
#endif

#define MagickPackageName "ImageMagick"
#define MagickCopyright  "(C) 1999 ImageMagick Studio LLC"
#define MagickLibVersion  0x712
#define MagickLibVersionText  "7.1.2"
#define MagickLibVersionNumber  10,0,1
#define MagickLibAddendum  "-13"
#define MagickLibInterface  10
#define MagickLibMinInterface  10
#if defined(__aarch64__) || defined(_M_ARM64)
#  if defined(__APPLE__)
#    define MagickPlatform "arm64-apple-darwin"
#  else
#    define MagickPlatform "aarch64-unknown-linux-gnu"
#  endif
#elif defined(__x86_64__) || defined(_M_X64)
#  if defined(__APPLE__)
#    define MagickPlatform "x86_64-apple-darwin"
#  else
#    define MagickPlatform "x86_64-pc-linux-gnu"
#  endif
#else
#  define MagickPlatform "unknown"
#endif
#define MagickppLibVersionText  "7.1.2"
#define MagickppLibVersionNumber  5:0:0
#define MagickppLibAddendum  "-13"
#define MagickppLibInterface  5
#define MagickppLibMinInterface  5
#define MagickReleaseDate  "2026-01-01"
#define MagickAuthoritativeURL  "https://imagemagick.org"
#define MagickAuthoritativeLicense  "https://imagemagick.org/script/license.php"
#define MagickHomeURL  "file:///usr/share/doc/ImageMagick-7/index.html"
#define MagickQuantumDepth  "Q16"
#define MagickQuantumRange  "65535"
#define MagickHDRI  "HDRI"
#define MagickVersion MagickPackageName " " MagickLibVersionText MagickLibAddendum " " MagickQuantumDepth " " MagickHDRI " " MagickReleaseDate " " MagickAuthoritativeURL

extern MagickExport char
  *GetMagickHomeURL(void);

extern MagickExport const char
  *GetMagickCopyright(void) magick_attribute((__const__)),
  *GetMagickDelegates(void) magick_attribute((__const__)),
  *GetMagickFeatures(void) magick_attribute((__const__)),
  *GetMagickLicense(void) magick_attribute((__const__)),
  *GetMagickPackageName(void) magick_attribute((__const__)),
  *GetMagickQuantumDepth(size_t *),
  *GetMagickQuantumRange(size_t *),
  *GetMagickReleaseDate(void) magick_attribute((__const__)),
  *GetMagickVersion(size_t *);

extern MagickExport void
  ListMagickVersion(FILE *);

#if defined(__cplusplus) || defined(c_plusplus)
}
#endif

#endif
