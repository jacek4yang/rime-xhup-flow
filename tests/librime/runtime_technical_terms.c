/* Real librime regression: continuous Xiaohe double-pinyin codes, then a single Space.
 * Use only a disposable deployment and public (term, code) fixtures on stdin. */
#include "runtime_module.h"
#include "joint_decision.h"

static int replay(RimeApi *api, const char *term, const char *code) {
  RimeSessionId session = api->create_session();
  if (!session || !api->select_schema(session, "xhup_flow")) {
    fputs("Flow schema unavailable\n", stderr);
    exit(2);
  }
  XhupDecision decision = {0};
  int all_handled = 1, early_commit = 0;
  for (const unsigned char *p = (const unsigned char *)code; *p; ++p) {
    all_handled &= !!api->process_key(session, *p, 0);
    RIME_STRUCT(RimeContext, page);
    if (!api->get_context(session, &page)) return 0;
    size_t length = (size_t)(p - (const unsigned char *)code) + 1;
    all_handled &= page.menu.num_candidates &&
        xhup_decision(api, session, &decision, 0, length, page.menu.candidates[0].text);
    api->free_context(&page);
    RIME_STRUCT(RimeCommit, event);
    if (api->get_commit(session, &event)) {
      early_commit = 1;
      api->free_commit(&event);
    }
  }
  const char *raw = api->get_input(session);
  int raw_match = raw && strcmp(raw, code) == 0;
  RIME_STRUCT(RimeContext, context);
  int has_context = api->get_context(session, &context);
  int rank1 = has_context && context.menu.num_candidates > 0 &&
              context.menu.candidates[0].text &&
              strcmp(context.menu.candidates[0].text, term) == 0;
  /* Bound diagnostic lookup so non-first entries are distinguishable from
   * terms absent from the tested candidate window. */
  int rank = 0;
  RimeCandidateListIterator iterator = {0};
  if (api->candidate_list_begin(session, &iterator)) {
    for (int index = 1; index <= 32 && api->candidate_list_next(&iterator); ++index) {
      if (iterator.candidate.text && strcmp(iterator.candidate.text, term) == 0) {
        rank = index;
        break;
      }
    }
    api->candidate_list_end(&iterator);
  }
  const int space_handled = api->process_key(session, 0x20, 0);
  RIME_STRUCT(RimeCommit, commit);
  int got_commit = api->get_commit(session, &commit);
  const char *text = got_commit && commit.text ? commit.text : "";
  raw = api->get_input(session);
  int result = all_handled && !early_commit && raw_match && rank1 &&
               space_handled && strcmp(text, term) == 0 && (!raw || !*raw);
  RIME_STRUCT(RimeCommit, duplicate);
  if (api->get_commit(session, &duplicate)) {
    result = 0;
    api->free_commit(&duplicate);
  }
  printf("%s\t%s\t%s\t%s\t%s\t%d\n", result ? "PASS" : "FAIL", term, code,
         has_context && context.menu.num_candidates > 0 && context.menu.candidates[0].text
             ? context.menu.candidates[0].text : "",
         text, rank);
  if (got_commit) api->free_commit(&commit);
  if (has_context) api->free_context(&context);
  api->destroy_session(session);
  return result;
}

int main(int argc, char **argv) {
  if (argc != 3) {
    fprintf(stderr, "usage: %s USER_DIR SHARED_DIR < term-codes.tsv\n", argv[0]);
    return 2;
  }
  RimeApi *api = rime_get_api();
  RIME_STRUCT(RimeTraits, traits);
  traits.user_data_dir = argv[1];
  traits.shared_data_dir = argv[2];
  traits.app_name = "rime.xhup-technical-terms-test";
  traits.min_log_level = 2;
  traits.log_dir = "";
  xhup_initialize(api, &traits);
  if (!api->find_module("lua") || !RIME_API_AVAILABLE(api, get_input) ||
      !RIME_API_AVAILABLE(api, candidate_list_begin)) {
    fputs("librime with Lua and get_input is required\n", stderr);
    return 2;
  }

  size_t count = 0, failures = 0;
  char line[256];
  while (fgets(line, sizeof(line), stdin)) {
    char *tab = strchr(line, '\t');
    const size_t length = strlen(line);
    if (!tab || tab == line || line[length - 1] != '\n') return 2;
    *tab++ = '\0';
    line[length - 1] = '\0';
    if (!*tab || tab[strspn(tab, "abcdefghijklmnopqrstuvwxyz")] != '\0') return 2;
    ++count;
    if (!replay(api, line, tab)) ++failures;
  }
  api->finalize();
  fprintf(stderr, "librime %s: %zu terms, %zu failed\n", api->get_version(), count, failures);
  return count && !failures && !ferror(stdin) ? 0 : 1;
}
