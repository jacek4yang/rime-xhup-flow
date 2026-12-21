/* Compile only the merged menu. Do not deploy unrelated user dictionaries. */
#include <rime_api.h>

int main(int argc, char **argv) {
  if (argc != 3) return 2;
  RimeApi *api = rime_get_api();
  RIME_STRUCT(RimeTraits, traits);
  traits.user_data_dir = argv[1];
  traits.shared_data_dir = argv[2];
  traits.app_name = "rime.xhup-install";
  traits.min_log_level = 2;
  traits.log_dir = "";
  api->setup(&traits);
  api->deployer_initialize(&traits);
  int ok = api->deploy_config_file("default.yaml", "config_version");
  api->finalize();
  return ok ? 0 : 1;
}
