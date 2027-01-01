/* Exercise the installed schema switch on a disposable, freshly deployed profile. */
#include "joint_decision.h"

static const char stock[] = "\u5438\u5f15\u804a";
static const char learned[] = "\u5438\u5f15\u4e86";
static const char teacher[] = "\u8001\u5e08";

typedef struct { char text[5][256]; } Head;

static int read_head(RimeApi *api, RimeSessionId s, const char *keys,
                     XhupDecision *last, Head *head, const char *first) {
  api->clear_composition(s);
  for (const char *p = keys; *p; ++p) {
    if (!api->process_key(s, *p, 0)) return 0;
  }
  RIME_STRUCT(RimeContext, ctx);
  if (!api->get_context(s, &ctx)) return 0;
  int ok = ctx.menu.num_candidates >= 5;
  for (int i = 0; ok && i < 5; ++i) {
    const char *text = ctx.menu.candidates[i].text;
    ok = text && strlen(text) < sizeof(head->text[i]);
    if (ok) strcpy(head->text[i], text);
  }
  api->free_context(&ctx);
  return ok && !strcmp(head->text[0], first) &&
      xhup_decision(api, s, last, 0, strlen(keys), first) && last->end == strlen(keys);
}

static int exercise(RimeApi *api, RimeSessionId s, RimeSessionId other) {
  if (!s || !other || !api->select_schema(s, "xhup_flow") ||
      !api->select_schema(other, "xhup_flow")) return 0;
  const char *option = "neural_ranker";
  Bool memory = api->get_option(s, "user_memory");
  Bool context = api->get_option(s, "context_ranker");
  XhupDecision a = {0}, b = {0};
  Head before, after, again;
  /* Check both unmodified defaults before changing any option. */
  if (!api->get_option(s, option) || !api->get_option(other, option) ||
      !read_head(api, s, "xiybln", &a, &after, learned)) return 0;
  api->set_option(s, option, False);
  if (api->get_option(s, option) || !api->get_option(other, option) ||
      !read_head(api, s, "xiybln", &a, &before, stock) ||
      !read_head(api, other, "xiybln", &b, &again, learned) ||
      !read_head(api, s, "lui", &a, &again, teacher) ||
      !read_head(api, other, "lui", &b, &again, teacher) ||
      !read_head(api, other, "lcui", &b, &again, teacher)) return 0;
  for (int i = 0; i < 5; ++i) {
    int matches = 0;
    for (int j = 0; j < 5; ++j) matches += !strcmp(before.text[i], after.text[j]);
    if (matches != 1) return 0;
  }
  if (!read_head(api, s, "xiybln", &a, &again, stock)) return 0;
  for (int i = 0; i < 5; ++i) if (strcmp(before.text[i], again.text[i])) return 0;
  api->set_option(s, option, True);
  if (!read_head(api, s, "xiybln", &a, &after, learned) ||
      !api->process_key(s, 0xff08, 0) || !api->process_key(s, 'n', 0) ||
      !xhup_decision(api, s, &a, 0, 6, learned) || !api->process_key(s, ' ', 0)) return 0;
  RIME_STRUCT(RimeCommit, commit);
  if (!api->get_commit(s, &commit)) return 0;
  int ok = commit.text && !strcmp(commit.text, learned);
  api->free_commit(&commit);
  return ok && memory == api->get_option(s, "user_memory") &&
      context == api->get_option(s, "context_ranker");
}

int main(int argc, char **argv) {
  if (argc != 3) return 2;
  RimeApi *api = rime_get_api();
  RIME_STRUCT(RimeTraits, traits);
  traits.user_data_dir = argv[1];
  traits.shared_data_dir = argv[2];
  traits.app_name = "rime.xhup-neural-test";
  traits.min_log_level = 2;
  traits.log_dir = "";
  api->setup(&traits);
  api->initialize(&traits);
  RimeSessionId s = api->create_session(), other = api->create_session();
  int ok = exercise(api, s, other);
  if (s) api->destroy_session(s);
  if (other) api->destroy_session(other);
  api->finalize();
  puts(ok ? "PASS neural switch, head, sessions, backspace and commit" : "FAIL neural switch");
  return ok ? 0 : 1;
}
