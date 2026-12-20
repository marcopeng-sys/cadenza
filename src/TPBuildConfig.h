// Build-time identity for the standalone remote-only test app.
// TP_TEST_BUILD=1 is injected only by Makefile when TEST_BUILD=1; the main
// (release) build leaves it undefined and keeps every original behaviour.
#ifndef TP_BUILD_CONFIG_H
#define TP_BUILD_CONFIG_H

#ifdef TP_TEST_BUILD
#define TP_SUPPORT_DIR "TempoTest"      // isolated Library/Caches support dir
#define TP_IS_TEST_BUILD 1
#else
#define TP_SUPPORT_DIR "Tempo"
#define TP_IS_TEST_BUILD 0
#endif

#endif
