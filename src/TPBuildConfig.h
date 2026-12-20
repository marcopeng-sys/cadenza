// Normal builds and internal companion tests keep their original identities.
// The public standalone preview keeps the tested feature set with its own runtime.
#ifndef TP_BUILD_CONFIG_H
#define TP_BUILD_CONFIG_H

#ifdef TP_MARCO_PREVIEW
#define TP_SUPPORT_DIR "TempoMarco"
#define TP_IS_TEST_BUILD 1
#define TP_MARCO_STANDALONE 1
#define TP_MUSIC_ROOT @"/var/mobile/Media/CadenzaMarco/Music"
#else
#define TP_MARCO_STANDALONE 0
#define TP_MUSIC_ROOT @"/var/mobile/Media/Music"
#ifdef TP_TEST_BUILD
#define TP_SUPPORT_DIR "TempoTest"      // isolated Library/Caches support dir
#define TP_IS_TEST_BUILD 1
#else
#define TP_SUPPORT_DIR "Tempo"
#define TP_IS_TEST_BUILD 0
#endif

#endif  // TP_MARCO_PREVIEW
#endif
