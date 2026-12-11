/* Outcome-only corpus replay: real keys plus literal Space; no raw text in results.
 * Feed a generated synthetic deployment and a local, hash-checked public fixture. */
#include "runtime_module.h"
#include <string.h>

static int take_commit(RimeApi *api, RimeSessionId s, const char *target) {
  RIME_STRUCT(RimeCommit, commit);
  if (!api->get_commit(s, &commit)) return 0;
  int match = target && commit.text && !strcmp(commit.text, target);
  api->free_commit(&commit);
  return match ? 2 : 1;
}

static int raw_equals(RimeApi *api, RimeSessionId s, const char *code, size_t n) {
  const char *raw = api->get_input(s);
  return raw && strlen(raw) == n && !memcmp(raw, code, n);
}

static int menu(RimeApi *api, RimeSessionId s, const char *target, int *first) {
  RIME_STRUCT(RimeContext, ctx);
  *first = 0;
  if (!api->get_context(s, &ctx)) return 0;
  int rank = 0;
  for (int i = 0; i < ctx.menu.num_candidates; ++i) {
    if (ctx.menu.candidates[i].text && !strcmp(ctx.menu.candidates[i].text, target)) {
      rank = i + 1;
      break;
    }
  }
  *first = ctx.menu.num_candidates > 0;
  api->free_context(&ctx);
  return rank;
}

int main(int argc, char **argv) {
  if (argc != 4) {
    fprintf(stderr, "usage: %s USER SHARED FIXTURE\n", argv[0]);
    return 2;
  }
  FILE *fixture = fopen(argv[3], "r");
  if (!fixture) return 2;
  RimeApi *api = rime_get_api();
  RIME_STRUCT(RimeTraits, traits);
  traits.user_data_dir = argv[1];
  traits.shared_data_dir = argv[2];
  traits.app_name = "rime.xhup-chinese-scale";
  traits.min_log_level = 3;
  traits.log_dir = "";
  xhup_initialize(api, &traits);
  if (!api->find_module("lua") || !RIME_API_AVAILABLE(api, get_input)) return 2;
  RimeConfig config = {0};
  Bool learning = True;
  if (!api->schema_open("xhup_flow", &config) ||
      !api->config_get_bool(&config, "flow/enable_user_dict", &learning) || learning) {
    fputs("refusing a deployment with unverified learning-off configuration\n", stderr);
    return 2;
  }
  api->config_close(&config);
  RimeSessionId s = api->create_session();
  if (!s || !api->select_schema(s, "xhup_flow")) return 2;
  api->set_option(s, "ascii_mode", 0);
  api->set_option(s, "context_ranker", 0);
  api->set_option(s, "joint_decoder", 0);
  api->set_option(s, "user_memory", 0);

  char line[1024];
  int failures = 0, cases = 0;
  puts("id\tkeys\tfirst_page_rank\tspace_exact\tretype_ok\tinput_ok\tdrained\tmenu");
  while (fgets(line, sizeof line, fixture)) {
    size_t size = strlen(line);
    if (size == 0 || line[size - 1] != '\n') return 2;
    line[size - 1] = '\0';
    char *code = strchr(line, '\t');
    if (!code) return 2;
    *code++ = '\0';
    char *target = strchr(code, '\t');
    if (!target) return 2;
    *target++ = '\0';
    size_t n = strlen(code);
    if (n < 2 || n > 128 || strspn(code, "abcdefghijklmnopqrstuvwxyz") != n
        || !*target || strchr(target, '\t')) return 2;
    api->clear_composition(s);
    if (take_commit(api, s, NULL)) return 2;
    int input_ok = 1;
    for (size_t i = 0; i < n; ++i) {
      int handled = api->process_key(s, (unsigned char)code[i], 0);
      int early = take_commit(api, s, NULL);
      input_ok &= handled && !early && raw_equals(api, s, code, i + 1);
    }
    int first = 0, rank = menu(api, s, target, &first);
    int handled = api->process_key(s, 0xff08, 0);
    int early = take_commit(api, s, NULL);
    int retype_ok = handled && !early && raw_equals(api, s, code, n - 1);
    handled = api->process_key(s, (unsigned char)code[n - 1], 0);
    early = take_commit(api, s, NULL);
    int first_after = 0;
    int rank_after = menu(api, s, target, &first_after);
    retype_ok &= handled && !early && raw_equals(api, s, code, n)
              && rank == rank_after && first == first_after;

    api->process_key(s, 0x20, 0);
    int exact = take_commit(api, s, target) == 2;
    const char *raw = api->get_input(s);
    int drained = (!raw || !*raw) && !take_commit(api, s, NULL);
    failures += !input_ok || !retype_ok;
    ++cases;
    printf("%s\t%zu\t%d\t%d\t%d\t%d\t%d\t%d\n",
           line, n, rank, exact && drained, retype_ok, input_ok, drained, first);
  }
  int file_error = ferror(fixture);
  fclose(fixture);
  api->destroy_session(s);
  api->finalize();
  fprintf(stderr, "librime %s cases=%d input_or_edit_failures=%d\n", api->get_version(), cases, failures);
  return file_error || !cases ? 2 : 0; /* Observational counts cannot gate themselves. */
}
