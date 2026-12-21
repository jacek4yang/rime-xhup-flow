/* Shipping-path probe. No option setters, custom patches or module injection. */
#include "joint_decision.h"

static int take(RimeApi *api, RimeSessionId s, const char *expected) {
  RIME_STRUCT(RimeCommit, c);
  if (!api->get_commit(s, &c)) return expected == NULL;
  int matches = expected && c.text && !strcmp(c.text, expected);
  api->free_commit(&c);
  return matches;
}

static int check_case(RimeApi *api, const char *keys, const char *target, int mixed) {
  RimeSessionId s = api->create_session();
  if (!s || !api->select_schema(s, "xhup_flow")) return 0;
  XhupDecision last = {0};
  int ok = 1;
  for (size_t n = 1; keys[n - 1]; ++n) {
    RIME_STRUCT(RimeContext, ctx);
    int handled = api->process_key(s, keys[n - 1], 0);
    const char *raw = api->get_input(s);
    int available = api->get_context(s, &ctx);
    int valid = handled && take(api, s, NULL) && raw && strlen(raw) == n &&
        !memcmp(raw, keys, n) && available && ctx.menu.num_candidates &&
        xhup_decision(api, s, &last, 0, n, ctx.menu.candidates[0].text);
    if (available) api->free_context(&ctx);
    if (!valid) {
      fprintf(stderr, "FAIL no fresh joint result at key %zu of %s\n", n, keys);
      ok = 0;
      break;
    }
  }
  if (ok) {
    ok = last.end == strlen(keys) && !strcmp(last.text, target) &&
        (!mixed || !strcmp(last.origin, "lattice")) &&
        api->process_key(s, ' ', 0) && take(api, s, target) && take(api, s, NULL);
    const char *raw = api->get_input(s);
    RIME_STRUCT(RimeContext, ctx);
    if ((raw && *raw) || !api->get_context(s, &ctx)) ok = 0;
    else {
      if (ctx.composition.length || ctx.menu.num_candidates) ok = 0;
      api->free_context(&ctx);
    }
    fprintf(stderr, "%s %s queries=%lu origin=%s span=%zu\n",
            ok ? "PASS" : "FAIL", keys, last.serial, last.origin, last.end);
  }
  if (ok && !strcmp(keys, "dnirx")) {
    char status[64] = "";
    if (!api->get_property(s, "xhup_flow_learning_status", status, sizeof(status))
        || !*status) ok = 0;
    else fprintf(stdout, "learning=%s\n", status);
  }
  api->destroy_session(s);
  return ok;
}

int main(int argc, char **argv) {
  if (argc != 4) return 2;
  FILE *file = fopen(argv[3], "r");
  if (!file) return 2;
  RimeApi *api = rime_get_api();
  RIME_STRUCT(RimeTraits, traits);
  traits.user_data_dir = argv[1];
  traits.shared_data_dir = argv[2];
  traits.app_name = "rime.xhup-install";
  traits.min_log_level = 2;
  traits.log_dir = "";
  api->setup(&traits);
  api->initialize(&traits);
  int ok = api->find_module("lua") != NULL;
  if (!ok) fputs("FAIL install or enable librime-plugin-lua, then redeploy\n", stderr);
  int cases = 0;
  char line[4096];
  while (fgets(line, sizeof(line), file)) {
    line[strcspn(line, "\r\n")] = 0;
    char *keys = strchr(line, '\t');
    if (!keys || !keys[1] || !*line) { ok = 0; break; }
    *keys++ = 0;
    ok &= check_case(api, keys, line, 0);
    ++cases;
  }
  ok &= !ferror(file) && cases == 6;
  fclose(file);
  ok &= check_case(api, "dnirx", "的你", 1);
  ok &= check_case(api, "nirxjqu", "你就是", 1);
  ok &= check_case(api, "jqunihc", "就是你好", 1);
  api->finalize();
  return ok ? 0 : 1;
}
