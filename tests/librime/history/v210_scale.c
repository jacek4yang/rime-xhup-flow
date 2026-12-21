/* Compile only for the historical half of a paired comparison. */
#include "../runtime_module.h"
#include <string.h>

static int configure_replay(RimeApi *api, RimeSessionId s, RimeConfig *config) {
  char version[64] = "";
  if (!api->config_get_string(config, "schema/version", version, sizeof(version)) ||
      strcmp(version, "2.1.0")) return 0;
  api->set_option(s, "joint_decoder", 1);
  return api->get_option(s, "joint_decoder");
}

static int process(RimeApi *api, RimeSessionId s, int key, size_t length) {
  /* 2.1 had no sequence number. Clear the volatile diagnostic before each
   * key. Single letters in that release were handled by the static table. */
  char status[96] = "";
  api->set_property(s, "xhup_flow_joint_decoder_status", "");
  if (!api->process_key(s, key, 0)) return 0;
  if (length < 2) return 1;
  api->get_property(s, "xhup_flow_joint_decoder_status", status, sizeof status);
  return !strcmp(status, "ready") || !strcmp(status, "bounded");
}

#include "../scale_replay.h"
