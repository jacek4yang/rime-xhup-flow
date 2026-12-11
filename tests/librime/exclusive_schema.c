/* Real deployed Rime selector contract; no UI/GTK simulation. */
#include "runtime_module.h"
#include <rime_api.h>
#include <stdio.h>
#include <string.h>

static int check_commit(RimeApi *api, RimeSessionId session, const char *keys,
                        int select, const char *expected) {
  int failed = 0;
  for (const unsigned char *key = (const unsigned char *)keys; *key; ++key) {
    if (!api->process_key(session, *key, 0)) failed = 1;
  }
  const char *raw = api->get_input(session);
  if (!raw || strcmp(raw, keys)) failed = 1;
  if (!api->process_key(session, select, 0)) failed = 1;
  RIME_STRUCT(RimeCommit, commit);
  if (api->get_commit(session, &commit)) {
    if (!commit.text || strcmp(commit.text, expected)) {
      fprintf(stderr, "unexpected commit: %s\n", commit.text ? commit.text : "(null)");
      failed = 1;
    }
    api->free_commit(&commit);
  } else failed = 1;
  raw = api->get_input(session);
  if (raw && *raw) failed = 1;
  api->clear_composition(session);
  fprintf(failed ? stderr : stdout, "%s selected Flow: %s + %s → %s\n",
          failed ? "FAIL" : "PASS", keys, select == ' ' ? "Space" : select == '2' ? "2" : "3", expected);
  return failed;
}

int main(int argc, char **argv) {
  if (argc != 3) return 2;
  RimeApi *api = rime_get_api();
  RIME_STRUCT(RimeTraits, traits);
  traits.shared_data_dir = argv[1];
  traits.user_data_dir = argv[2];
  traits.distribution_name = "XHUP exclusive schema verification";
  traits.distribution_code_name = "xhup_exclusive_test";
  traits.distribution_version = "1";
  traits.app_name = "rime.xhup_exclusive_test";
  if (getenv("XHUP_EXCLUSIVE_TEST_NO_LUA")) {
    static const char *modules[] = {"default", NULL};
    traits.modules = modules;
    api->setup(&traits);
    api->initialize(&traits);
    if (api->find_module("lua")) return 2;
  } else {
    xhup_initialize(api, &traits);
  }
  int failed = 0;
  RimeSchemaList list = {0};
  if (!api->get_schema_list(&list)) {
    fprintf(stderr, "FAIL schema list unavailable\n"); failed = 1;
  } else {
    if (list.size != 1 || strcmp(list.list[0].schema_id, "xhup_flow")) {
      fprintf(stderr, "FAIL exclusive schema list: count=%zu\n", list.size); failed = 1;
    }
    api->free_schema_list(&list);
  }
  RimeSessionId session = api->create_session();
  char current[128] = "";
  if (!session || !api->get_current_schema(session, current, sizeof(current)) || strcmp(current, "xhup_flow")) {
    fprintf(stderr, "FAIL default active schema: %s\n", current); failed = 1;
  }
  const int lua_present = api->find_module("lua") != NULL;
  if (!failed) {
    api->set_option(session, "ascii_mode", 0);
    if (lua_present) {
      failed |= check_commit(api, session, "buihys", ' ', "不常用");
      failed |= check_commit(api, session, "gvyt", ' ', "规约");
      failed |= check_commit(api, session, "gvyt", '2', "鲑");
      failed |= check_commit(api, session, "gvyt", '3', "归约");
      failed |= check_commit(api, session, "gvyt", ' ', "规约");
    } else {
      // The same public schema keeps an exact fixed route without the plugin.
      failed |= check_commit(api, session, "womf", ' ', "我们");
      failed |= check_commit(api, session, "gvyt", ' ', "鲑");
    }
  }
  if (session) api->destroy_session(session);
  api->finalize();
  if (!failed) puts("PASS exclusive Rime selector: only xhup_flow; active default xhup_flow");
  return failed;
}
