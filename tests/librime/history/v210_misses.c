#include "../runtime_module.h"
#include <string.h>

static int configure_trace(RimeApi *api, RimeSessionId s, RimeConfig *config) {
  char version[64] = "";
  if (!api->config_get_string(config, "schema/version", version, sizeof(version))
      || strcmp(version, "2.1.0")) return 0;
  api->set_option(s, "joint_decoder", 1);
  return api->get_option(s, "joint_decoder");
}
#include "../diagnose_misses.h"
