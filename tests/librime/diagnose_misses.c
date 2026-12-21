#include "runtime_module.h"
#include <string.h>

static int configure_trace(RimeApi *api, RimeSessionId s, RimeConfig *config) {
  char version[64] = "";
  (void)s;
  return api->config_get_string(config, "schema/version", version, sizeof(version))
         && !strncmp(version, "3.", 2);
}
#include "diagnose_misses.h"
