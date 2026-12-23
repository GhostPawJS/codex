/* Pins the wall clock of a process to CODEX_TEST_NOW (milliseconds). */
#include <stdlib.h>
#include <sys/time.h>

#ifdef __APPLE__
#define FROZEN frozen
#else
#define FROZEN gettimeofday
#endif

int FROZEN(struct timeval *restrict now, void *restrict zone) {
  long long ms = atoll(getenv("CODEX_TEST_NOW"));
  (void)zone;
  now->tv_sec = ms / 1000;
  now->tv_usec = (int)(ms % 1000) * 1000;
  return 0;
}

#ifdef __APPLE__
__attribute__((used, section("__DATA,__interpose"))) static struct { const void *new, *old; } hook = {
    (const void *)frozen, (const void *)gettimeofday};
#endif
