/* Compare the opt-in native schema to frozen Static, not to a model. */
#include <rime_api.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static RimeApi *api;

static RimeSessionId start(const char *schema) {
  RimeSessionId s = api->create_session();
  if (!s || !api->select_schema(s, schema)) {
    fprintf(stderr, "schema unavailable: %s\n", schema);
    exit(2);
  }
  api->set_option(s, "ascii_mode", 0);
  return s;
}

static int press(RimeSessionId s, const char *code) {
  api->clear_composition(s);
  for (const unsigned char *p = (const unsigned char *)code; *p; ++p) {
    if (!api->process_key(s, *p, 0)) return 0;
    RIME_STRUCT(RimeCommit, early);
    if (api->get_commit(s, &early)) {
      api->free_commit(&early);
      return 0;
    }
  }
  const char *input = api->get_input(s);
  return input && !strcmp(input, code);
}

static int rank(RimeSessionId s, const char *word) {
  RimeCandidateListIterator it = {0};
  if (!api->candidate_list_begin(s, &it)) return 0;
  int found = 0;
  for (int i = 1; i <= 4096 && api->candidate_list_next(&it); ++i) {
    if (!strcmp(word, it.candidate.text)) {
      found = i;
      break;
    }
  }
  api->candidate_list_end(&it);
  return found;
}

static int commit_equals(RimeSessionId s, int position, const char *word) {
  int handled = position == 1 ? api->process_key(s, 0x20, 0)
                            : api->select_candidate(s, position - 1);
  if (!handled) return 0;
  RIME_STRUCT(RimeCommit, commit);
  if (!api->get_commit(s, &commit)) return 0;
  int pass = commit.text && !strcmp(commit.text, word);
  api->free_commit(&commit);
  const char *raw = api->get_input(s);
  RIME_STRUCT(RimeCommit, extra);
  if (api->get_commit(s, &extra)) {
    api->free_commit(&extra);
    return 0;
  }
  return pass && (!raw || !*raw);
}

static int preserved(RimeSessionId old, RimeSessionId preview, const char *code) {
  if (!press(old, code) || !press(preview, code)) return 0;
  RimeCandidateListIterator a = {0}, b = {0};
  int has_a = api->candidate_list_begin(old, &a);
  int has_b = api->candidate_list_begin(preview, &b);
  int pass = has_a && has_b, count = 0;
  // All original candidates must remain the exact same prefix.
  while (pass && api->candidate_list_next(&a)) {
    ++count;
    pass = api->candidate_list_next(&b) && !strcmp(a.candidate.text, b.candidate.text);
  }
  if (has_a) api->candidate_list_end(&a);
  if (has_b) api->candidate_list_end(&b);
  return pass && count > 0;
}

int main(int argc, char **argv) {
  if (argc != 3) {
    fprintf(stderr, "usage: %s USER SHARED < probe.tsv\n", argv[0]);
    return 2;
  }
  api = rime_get_api();
  RIME_STRUCT(RimeTraits, traits);
  traits.user_data_dir = argv[1];
  traits.shared_data_dir = argv[2];
  traits.app_name = "rime.xhup-four-key-preview-test";
  traits.min_log_level = 2;
  traits.log_dir = "";
  // Both schemas are intentionally native-only; don't load Lua or user modules.
  static const char *modules[] = {"default", NULL};
  traits.modules = modules;
  api->setup(&traits);
  api->initialize(&traits);
  if (api->find_module("lua")) {
    fputs("preview smoke test needs a clean native-only process\n", stderr);
    return 2;
  }
  if (!RIME_API_AVAILABLE(api, candidate_list_begin) ||
      !RIME_API_AVAILABLE(api, get_input) || !RIME_API_AVAILABLE(api, select_candidate)) return 2;
  RimeSessionId old = start("xhup_flow_static"), preview = start("xhup_four_key");
  char line[256];
  int controls = 0, probes = 0, failures = 0;
  while (fgets(line, sizeof(line), stdin)) {
    size_t size = strlen(line);
    if (!size || line[size - 1] != '\n') return 2;
    line[size - 1] = '\0';
    char *term = strchr(line, '\t');
    if (!term) {
      int pass = preserved(old, preview, line);
      if (!pass) printf("FAIL\tprotected\t%s\n", line);
      failures += !pass;
      ++controls;
      continue;
    }
    *term++ = '\0';
    int found = press(preview, line) ? rank(preview, term) : 0;
    int pass = found && commit_equals(preview, found, term);
    printf("%s\t%s\t%s\t%d\n", pass ? "PASS" : "FAIL", line, term, found);
    failures += !pass;
    ++probes;
  }
  api->destroy_session(old);
  api->destroy_session(preview);
  api->finalize();
  printf("librime %s: %d static prefix controls, %d committed words, %d failures\n",
         api->get_version(), controls, probes, failures);
  return failures || ferror(stdin) || !probes ? 1 : 0;
}
