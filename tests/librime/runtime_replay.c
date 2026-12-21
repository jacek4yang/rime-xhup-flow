/* Real librime per-key contracts. Bounded top-256 reachability, not exhaustive menu proof.
 * No user corpus: isolated deployment, fixed public regression strings, learning off.
 */
#define _POSIX_C_SOURCE 200809L
#include "runtime_module.h"
#include <rime_api.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <dlfcn.h>
#include "profile_runtime.h"
#include "joint_decision.h"

#define LOOKUP 256
#define HEAD 16
#define TEXT 2048
static RimeApi *r;
static int failures, checks, observe;
static void (*profile_snapshot)(struct XhupRuntimeProfile *);
static const char *schema_id = "xhup_flow";
static int page_only, disable_hints;
static XhupDecision last_decision;
typedef struct {
  char input[256], preedit[TEXT], menu[HEAD][TEXT];
  int count, target_rank, prefix_rank, sel_start, sel_end, page_size;
  long long menu_ready_ns;
#ifdef XHUP_MEASURE_THREAD_CPU
  long long menu_cpu_ns;
#endif
  struct XhupRuntimeProfile menu_profile;
} State;

static void copy(char *dst, size_t size, const char *src) {
  if (!src) src = "";
  if (strlen(src) >= size) { fputs("snapshot buffer exceeded\n", stderr); exit(2); }
  strcpy(dst, src);
}
static void json(const char *s) {
  putchar('"');
  for (; *s; ++s) {
    unsigned char c = (unsigned char)*s;
    if (c == '"' || c == '\\') { putchar('\\'); putchar(c); }
    else if (c < 32) printf("\\u%04x", c);
    else putchar(c);
  }
  putchar('"');
}
static long long now(void) {
  struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
  return (long long)t.tv_sec * 1000000000LL + t.tv_nsec;
}
#ifdef XHUP_MEASURE_THREAD_CPU
static long long thread_now(void) {
  struct timespec t;
  if (clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)) {
    perror("CLOCK_THREAD_CPUTIME_ID"); exit(2);
  }
  return (long long)t.tv_sec * 1000000000LL + t.tv_nsec;
}
#endif
static void check(int ok, const char *contract) {
  ++checks; if (!ok) ++failures;
  fprintf(stderr, "%s %s\n", ok ? "PASS" : "FAIL", contract);
}
static void init_profile(void) {
  profile_snapshot = (void (*)(struct XhupRuntimeProfile *))
      dlsym(RTLD_DEFAULT, "xhup_profile_snapshot");
  if (getenv("XHUP_REQUIRE_PROFILE") && !profile_snapshot) {
    fputs("required instrumented Lua VM unavailable\n", stderr);
    exit(2);
  }
}
static void print_profile_delta(const char *name,
    const struct XhupRuntimeProfile *before, const struct XhupRuntimeProfile *after) {
  printf(",\"%s\":{", name);
#define DELTA(field) printf("\"" #field "\":%llu,", \
    (unsigned long long)(after->field - before->field))
  DELTA(allocation_calls); DELTA(requested_bytes); DELTA(growth_bytes);
  DELTA(free_calls); DELTA(incremental_collections); DELTA(generational_collections);
  DELTA(dict_lookups); DELTA(native_queries);
#undef DELTA
  printf("\"live_bytes\":%llu,\"peak_bytes\":%llu}",
      (unsigned long long)after->live_bytes, (unsigned long long)after->peak_bytes);
}
static RimeSessionId start(void) {
  long long before = now();
  RimeSessionId s = r->create_session();
  if (!s || !r->select_schema(s, schema_id)) { fputs("schema unavailable\n", stderr); exit(2); }
  last_decision = (XhupDecision){0};
  if (disable_hints) r->set_option(s, "quick_hint", False);
  fprintf(stderr, "XHUP_SESSION_START_NS %lld\n", now() - before);
#ifdef XHUP_MEASURE_THREAD_CPU
  fprintf(stderr, "XHUP_QUICK_HINT %s\n", r->get_option(s, "quick_hint") ? "on" : "off");
#endif
  return s;
}
static State snapshot(RimeSessionId s, const char *target, const char *prefix) {
  State out = {0}; out.target_rank = out.prefix_rank = -1;
  copy(out.input, sizeof(out.input), r->get_input(s));
  RIME_STRUCT(RimeContext, ctx);
  if (r->get_context(s, &ctx)) {
    copy(out.preedit, sizeof(out.preedit), ctx.composition.preedit);
    out.sel_start = ctx.composition.sel_start; out.sel_end = ctx.composition.sel_end;
    out.page_size = ctx.menu.page_size;
    r->free_context(&ctx);
  }
  out.menu_ready_ns = now(); /* Includes actual first-page materialization. */
#ifdef XHUP_MEASURE_THREAD_CPU
  out.menu_cpu_ns = thread_now();
#endif
  if (profile_snapshot) profile_snapshot(&out.menu_profile);
  RimeCandidateListIterator it = {0};
  if (r->candidate_list_begin(s, &it)) {
    for (int i = 0; i < (page_only ? out.page_size : LOOKUP) && r->candidate_list_next(&it); ++i) {
      const char *text = it.candidate.text ? it.candidate.text : "";
      if (i < HEAD) { copy(out.menu[i], TEXT, text); ++out.count; }
      if (target && !strcmp(text, target) && out.target_rank < 0) out.target_rank = i;
      if (prefix && !strncmp(text, prefix, strlen(prefix)) && out.prefix_rank < 0) out.prefix_rank = i;
    }
    r->candidate_list_end(&it);
  }
  return out;
}
static State step_from(size_t start_at, RimeSessionId s, const char *name, int key, const char *target, const char *prefix) {
  struct XhupRuntimeProfile before_profile = {0}, after_profile = {0};
  if (profile_snapshot) profile_snapshot(&before_profile);
#ifdef XHUP_MEASURE_THREAD_CPU
  long long cpu_before = thread_now();
#endif
  long long before = now(); int handled = r->process_key(s, key, 0);
  long long elapsed = now() - before;
  State state = snapshot(s, target, prefix);
  long long probe_end = now();
  if (!last_decision.serial && state.input[0]) {
    char status[96] = "unavailable";
    r->get_property(s, "xhup_flow_learning_status", status, sizeof(status));
    fprintf(stderr, "XHUP_LEARNING_STATUS %s\n", status);
  }
  /* Receipts are checked after the first-page timestamp. The editor can
   * query a shorter prefix or the remaining suffix of a selected segment. */
  if (state.input[0]) {
    const size_t caret = r->get_caret_pos(s);
    const size_t length = caret ? caret : strlen(state.input);
    if (!handled || !state.count || start_at >= length ||
        !xhup_decision(r, s, &last_decision, start_at, length - start_at, state.menu[0]))
      check(0, "every editing query returns a fresh joint result for its active span");
  }
  if (profile_snapshot) profile_snapshot(&after_profile);
  printf("{\"case\":"); json(name);
  printf(",\"key\":%d,\"handled\":%d,\"keypress_ns\":%lld,\"key_to_menu_ns\":%lld,\"first_page_ns\":%lld,\"bounded_probe_ns\":%lld,\"probe_only_ns\":%lld,\"page_size\":%d,\"raw\":",
      key, handled, elapsed, state.menu_ready_ns - before,
      state.menu_ready_ns - before - elapsed, probe_end - before,
      probe_end - state.menu_ready_ns, state.page_size); json(state.input);
  printf(",\"preedit\":"); json(state.preedit);
  printf(",\"selection\":[%d,%d],\"target_rank\":%d,\"prefix_rank\":%d,\"head\":[",
      state.sel_start, state.sel_end, state.target_rank, state.prefix_rank);
  for (int i = 0; i < state.count; ++i) { if (i) putchar(','); json(state.menu[i]); }
  putchar(']');
#ifdef XHUP_MEASURE_THREAD_CPU
  printf(",\"key_to_menu_cpu_ns\":%lld", state.menu_cpu_ns - cpu_before);
#endif
  if (profile_snapshot) {
    print_profile_delta("profile_to_first_page", &before_profile, &state.menu_profile);
    print_profile_delta("profile_probe", &state.menu_profile, &after_profile);
  }
  puts("}");
  return state;
}
static State step(RimeSessionId s, const char *name, int key, const char *target, const char *prefix) {
  return step_from(0, s, name, key, target, prefix);
}
static int equal(const State *a, const State *b) {
  if (strcmp(a->input, b->input) || strcmp(a->preedit, b->preedit) ||
      a->count != b->count || a->target_rank != b->target_rank ||
      a->prefix_rank != b->prefix_rank || a->sel_start != b->sel_start || a->sel_end != b->sel_end) return 0;
  for (int i = 0; i < a->count; ++i) if (strcmp(a->menu[i], b->menu[i])) return 0;
  return 1;
}
static State type(RimeSessionId s, const char *name, const char *keys, const char *target, const char *prefix) {
  State state = {0};
  for (const char *p = keys; *p; ++p) state = step(s, name, (unsigned char)*p, target, prefix);
  return state;
}
static void selected_commit(RimeSessionId s, const State *state, const char *target, const char *name) {
  check(state->target_rank >= 0, name);
  if (state->target_rank < 0) return;
  check(r->select_candidate(s, (size_t)state->target_rank), "native selection accepted");
  RIME_STRUCT(RimeCommit, commit);
  if (!r->get_commit(s, &commit)) {
    check(0, "full selection produces a commit without forced flush"); return;
  }
  printf("{\"case\":"); json(name);
  printf(",\"event\":\"selection_commit\",\"commit\":"); json(commit.text ? commit.text : "");
  printf(",\"remaining_raw\":"); json(r->get_input(s) ? r->get_input(s) : ""); puts("}");
  check(commit.text && !strcmp(commit.text, target), "selected target committed exactly once");
  check(!r->get_input(s) || !*r->get_input(s), "full candidate consumes all input");
  r->free_commit(&commit);
  RIME_STRUCT_INIT(RimeCommit, commit);
  int duplicate = r->get_commit(s, &commit);
  check(!duplicate, "commit drained (no duplicate)");
  if (duplicate) r->free_commit(&commit);
}
int main(int argc, char **argv) {
  if (argc != 4) { fprintf(stderr, "usage: %s USER SHARED --qualify|--observe|--learn\n", argv[0]); return 2; }
  observe = !strcmp(argv[3], "--observe");
  int learning = !strcmp(argv[3], "--learn");
  if (!observe && !learning && strcmp(argv[3], "--qualify")) return 2;
  init_profile();
  r = rime_get_api();
  RIME_STRUCT(RimeTraits, traits);
  traits.user_data_dir = argv[1]; traits.shared_data_dir = argv[2];
  traits.app_name = "xhup.native-replay"; traits.min_log_level = 2; traits.log_dir = "";
  xhup_initialize(r, &traits);
  check(r->find_module("lua") != NULL, "librime Lua module registered");
  RimeConfig config = {0};
  if (!r->schema_open("xhup_flow", &config)) return 2;
  Bool enabled = True;
  check(r->config_get_bool(&config, "flow/enable_user_dict", &enabled) && !!enabled == learning,
        "Flow compiled native learning matches requested test mode");
  enabled = True;
  check(r->config_get_bool(&config, "flow_lookup/enable_user_dict", &enabled) && !enabled,
        "lexical lookup remains read-only independently of learning mode");
  r->config_close(&config);
  if (!RIME_API_AVAILABLE(r, candidate_list_begin) || !RIME_API_AVAILABLE(r, get_input)) return 2;

  /* #151: legal jbz + pending q, then complete qu. No demand that ambiguous
   * jb+zq top-1 already be 进去; require the valid 进 prefix remain represented. */
  RimeSessionId s = start();
  State short_state = type(s, "151", "jbzq", "进去", "进");
  check(short_state.prefix_rank >= 0, "#151 intermediate 进 prefix exists in top256");
  check(!strcmp(short_state.input, "jbzq"), "#151 raw pending keys retained");
  State complete = step(s, "151", 'u', "进去", "进");
  check(complete.target_rank >= 0, "#151 jbzqu reaches 进去 in top256");
  State undone = step(s, "151", 0xff08, "进去", "进");
  check(equal(&short_state, &undone), "#151 backspace restores full captured state");
  State redone = step(s, "151", 'u', "进去", "进");
  check(equal(&complete, &redone), "#151 extension deterministic");
  selected_commit(s, &redone, "进去", "#151 selectable target");
  r->destroy_session(s);

  /* #150: pending first key must not erase a reachable complete prefix. */
  const char *keys = "nihcvegeuurufawojtdesuduhduikeyi";
  const char *sentence = "你好这个输入法我觉得速度还是可以";
  s = start();
  State base = type(s, "150", keys, sentence, sentence);
  check(base.target_rank >= 0, "#150 complete sentence reachable in top256");
  State pending = step(s, "150", 'd', sentence, sentence);
  check(pending.prefix_rank >= 0, "#150 pending d preserves decoded sentence prefix");
  char expected[256]; snprintf(expected, sizeof(expected), "%sd", keys);
  check(!strcmp(pending.input, expected), "#150 pending d remains in raw input");
  State restored = step(s, "150", 0xff08, sentence, sentence);
  check(equal(&base, &restored), "#150 backspace restores complete prefix state");
  step(s, "150", 'd', sentence, sentence);
  State extended = step(s, "150", 'e', "你好这个输入法我觉得速度还是可以的", sentence);
  check(extended.prefix_rank >= 0, "#150 de extension preserves decoded sentence prefix");
  r->clear_composition(s);
  State cleared = snapshot(s, NULL, NULL);
  check(!cleared.input[0], "clear/reset empties raw composition");
  r->destroy_session(s);

  /* Selecting the pending prefix must not commit/drop/duplicate its raw tail. */
  s = start();
  State partial = type(s, "pending-selection", expected, sentence, sentence);
  check(partial.target_rank >= 0, "pending exact prefix selectable");
  if (partial.target_rank >= 0) {
    check(r->select_candidate(s, (size_t)partial.target_rank), "pending selection accepted");
    RIME_STRUCT(RimeCommit, early);
    char prior[TEXT] = "";
    if (r->get_commit(s, &early)) {
      copy(prior, sizeof(prior), early.text); r->free_commit(&early);
      check(0, "partial selection must not commit an incomplete composition");
    }
    const char *raw = r->get_input(s);
    check(raw && *raw && raw[strlen(raw)-1] == 'd', "partial selection preserves pending d");
    State last = step_from(strlen(keys), s, "pending-selection", 'e', "的", NULL);
    check(last.target_rank >= 0, "pending tail can finish after selection");
    if (last.target_rank >= 0) {
      check(r->select_candidate(s, (size_t)last.target_rank), "finished tail selectable");
      RIME_STRUCT(RimeCommit, final);
      int committed = r->get_commit(s, &final);
      check(committed, "pending selection final commit");
      if (committed) {
        char joined[TEXT*2];
        snprintf(joined, sizeof(joined), "%s%s", prior, final.text ? final.text : "");
        check(!strcmp(joined, "你好这个输入法我觉得速度还是可以的"), "partial plus tail committed exactly once");
        r->free_commit(&final);
      }
    }
  }
  r->destroy_session(s);

  /* Real character mappings, not fixed chunking or dictionary additions. */
  const char *left[] = {"ni", "nir", "nirx"}, *right[] = {"hc", "hcn", "hcnz"};
  for (int i = 0; i < 3; ++i) for (int j = 0; j < 3; ++j) {
    char code[16], name[32]; snprintf(code, sizeof(code), "%s%s", left[i], right[j]);
    snprintf(name, sizeof(name), "segmentation-%d+%d", i+2, j+2);
    s = start(); State a = type(s, name, code, "你好", "你");
    check(a.target_rank >= 0, name);
    r->destroy_session(s); s = start();
    State b = type(s, name, code, "你好", "你");
    check(equal(&a, &b), "new-session replay deterministic");
    selected_commit(s, &b, "你好", name);
    r->destroy_session(s);
  }
  /* Independently authored multi-boundary probes; not added to any dictionary. */
  const char *triples[][2] = {
    {"nihcnzqu", "你好去"}, {"nirxhcnzqu", "你好去"},
    {"nihcnzjbzqu", "你好进去"}, {"nirxhcnznirx", "你好你"},
    {"llzikafw", "量子咖啡"}, {"kafwllzi", "咖啡量子"},
    {"nihcnznihcnzqu", "你好你好去"},
    {"nihcnznihcnznihcnzqu", "你好你好你好去"}
  };
  for (size_t i = 0; i < sizeof(triples)/sizeof(triples[0]); ++i) {
    char name[48]; snprintf(name, sizeof(name), "independent-multi-boundary-%zu", i);
    s = start(); State state = type(s, name, triples[i][0], triples[i][1], NULL);
    selected_commit(s, &state, triples[i][1], name); r->destroy_session(s);
  }
  r->finalize();
  fprintf(stderr, "RESULT %s checks=%d failures=%d lookup_bound=%d captured_head=%d\n",
      observe ? "OBSERVATION_NOT_ACCEPTANCE" : learning ? "LEARNING_QUALIFICATION" : "QUALIFICATION", checks, failures, LOOKUP, HEAD);
  return failures && !observe ? 1 : 0;
}
