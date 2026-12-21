/* Supplementary graph inspection, never accepted as a replay transcript. */
#include "candidate_match.h"

int main(int argc, char **argv) {
  if (argc != 3) return 2;
  RimeApi *api = rime_get_api();
  RIME_STRUCT(RimeTraits, traits);
  traits.user_data_dir = argv[1];
  traits.shared_data_dir = argv[2];
  traits.app_name = "rime.xhup-miss-diagnostics";
  traits.min_log_level = 3;
  traits.log_dir = "";
  xhup_initialize(api, &traits);
  if (!api->find_module("lua")) return 2;
  RimeConfig config = {0};
  Bool learning = True;
  if (!api->schema_open("xhup_flow", &config) ||
      !api->config_get_bool(&config, "flow/enable_user_dict", &learning) || learning) return 2;
  RimeSessionId s = api->create_session();
  if (!s || !api->select_schema(s, "xhup_flow") || !configure_trace(api, s, &config)) return 2;
  api->config_close(&config);
  char line[4096], previous[129] = "";
  while (fgets(line, sizeof(line), stdin)) {
    char *code = strchr(line, '\t');
    if (!code || !strchr(line, '\n')) return 2;
    *code++ = 0;
    char *target = strchr(code, '\t');
    if (!target) return 2;
    *target++ = 0;
    target[strcspn(target, "\r\n")] = 0;
    if (!*target || !*line || strlen(code) < 2 || strlen(code) > 128 ||
        strspn(code, "abcdefghijklmnopqrstuvwxyz") != strlen(code)) return 2;
    api->clear_composition(s);
    if (!strcmp(code, previous)) {
      if (!xhup_assign_input(s, !strcmp(code, "qq") ? "aa" : "qq")) return 2;
      api->clear_composition(s);
    }
    strcpy(previous, code);
    api->set_property(s, "xhup_diagnostic_target", target);
    api->set_property(s, "xhup_diagnostic_stage", "");
    XhupCandidateMatch match;
    if (!xhup_assign_input(s, code) || !xhup_candidate_match(s, target, 256, &match)) return 2;
    char stage[32] = "", status[32] = "";
    api->get_property(s, "xhup_diagnostic_stage", stage, sizeof(stage));
    api->get_property(s, "xhup_flow_joint_decoder_status", status, sizeof(status));
    if (!*stage || (strcmp(status, "bounded") && strcmp(status, "ready"))) {
      fprintf(stderr, "missing search trace at %s\n", line);
      return 1;
    }
    printf("%s\t%s\t%s\t%d\n", line, stage, status, match.complete_rank+1);
  }
  int error = ferror(stdin);
  api->destroy_session(s);
  api->finalize();
  return error ? 2 : 0;
}
