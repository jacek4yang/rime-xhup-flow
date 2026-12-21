/* Shared measurement procedure. Each executable supplies exactly one
 * configure_replay and process implementation at compile time. */
#include "candidate_match.h"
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

/* Fully consumed spans only. Keep the original first-page transcript and
 * optionally emit the deeper SDK rank and selection outcome separately. */
static int complete_rank(RimeApi *api, RimeSessionId s, const char *target, int *first) {
  RIME_STRUCT(RimeContext, ctx);
  *first = 0;
  if (!api->get_context(s, &ctx)) return -1;
  *first = ctx.menu.num_candidates > 0;
  int page = ctx.menu.page_size;
  api->free_context(&ctx);
  XhupCandidateMatch match;
  if ((*first && page != 5) || !xhup_candidate_match(s, target, 256, &match)) return -1;
  return match.complete_rank + 1;
}

int main(int argc, char **argv) {
  if (argc != 4 && argc != 5) {
    fprintf(stderr, "usage: %s USER SHARED FIXTURE [DEEP_RESULTS]\n", argv[0]);
    return 2;
  }
  FILE *fixture = fopen(argv[3], "r");
  if (!fixture) return 2;
  FILE *deep = argc == 5 ? fopen(argv[4], "wx") : NULL;
  if (argc == 5 && !deep) return 2;
  if (deep) fprintf(deep, "id\trank256\tselected_exact\tspace_result\n");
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
  RimeSessionId s = api->create_session();
  if (!s || !api->select_schema(s, "xhup_flow")) return 2;
  if (!configure_replay(api, s, &config)) return 2;
  api->config_close(&config);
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
      int handled = process(api, s, (unsigned char)code[i], i + 1);
      int early = take_commit(api, s, NULL);
      input_ok &= handled && !early && raw_equals(api, s, code, i + 1);
    }
    int first = 0, rank = complete_rank(api, s, target, &first);
    int handled = process(api, s, 0xff08, n - 1);
    int early = take_commit(api, s, NULL);
    int retype_ok = handled && !early && raw_equals(api, s, code, n - 1);
    handled = process(api, s, (unsigned char)code[n - 1], n);
    early = take_commit(api, s, NULL);
    int first_after = 0;
    int rank_after = complete_rank(api, s, target, &first_after);
    retype_ok &= handled && !early && raw_equals(api, s, code, n)
              && rank == rank_after && first == first_after;

    if (rank < 0 || rank_after < 0) return 2;
    int space = api->process_key(s, 0x20, 0);
    int result = take_commit(api, s, target);
    int exact = space && result == 2;
    const char *raw = api->get_input(s);
    int duplicate = take_commit(api, s, NULL);
    int drained = (!raw || !*raw) && !duplicate;
    int selected = 0;
    if (rank) {
      api->clear_composition(s);
      for (size_t i = 0; i < n; ++i) {
        int handled_key = process(api, s, (unsigned char)code[i], i + 1);
        input_ok &= handled_key && !take_commit(api, s, NULL) && raw_equals(api, s, code, i + 1);
      }
      selected = api->select_candidate(s, (size_t)rank - 1) && take_commit(api, s, target) == 2;
      raw = api->get_input(s);
      selected &= (!raw || !*raw) && !take_commit(api, s, NULL);
    }
    if (deep) fprintf(deep, "%s\t%d\t%d\t%d\n", line, rank, selected, result);
    failures += !input_ok || !retype_ok || !space || !result || !drained || !first
             || (rank && !selected) || (rank == 1) != exact;
    ++cases;
    printf("%s\t%zu\t%d\t%d\t%d\t%d\t%d\t%d\n",
           line, n, rank <= 5 ? rank : 0, exact && drained, retype_ok, input_ok, drained, first);
  }
  int file_error = ferror(fixture);
  fclose(fixture);
  if (deep && fclose(deep)) return 2;
  api->destroy_session(s);
  api->finalize();
  fprintf(stderr, "librime %s cases=%d input_or_edit_failures=%d\n", api->get_version(), cases, failures);
  return file_error || !cases ? 2 : (failures ? 1 : 0);
}
