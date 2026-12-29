// gone.dylib, inserted into one of the engine's helpers by scripts/scenario.sh (helper-framework-gone … folder): the
// helper loads Cra Framework, and right after that the framework's versioned folder goes, as when an update replaces
// Cra.app under a helper that is starting. No waiting: the folder is there for the load and gone for all that follows.
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void *load_then_lose_the_folder(const char *path, int mode) {
  void *image = dlopen(path, mode);
  const char *from = getenv("CRA_TEST_GONE_FROM"), *to = getenv("CRA_TEST_GONE_TO");
  if (image && from && to && path && strstr(path, "/Cra Framework")) rename(from, to);
  return image;
}

__attribute__((used, section("__DATA,__interpose"))) static const struct {
  const void *with, *what;
} hook = {(const void *)load_then_lose_the_folder, (const void *)dlopen};
