/* Outcome-only replay. Use a fresh, empty, learning-off measurement profile. */
#include "runtime_module.h"
#include "joint_decision.h"

static XhupDecision last;
static int configure_replay(RimeApi *api, RimeSessionId s, RimeConfig *config) {
  (void)api;
  (void)s;
  (void)config;
  return 1;
}

static int process(RimeApi *api, RimeSessionId s, int key, size_t length) {
  if (!api->process_key(s, key, 0)) return 0;
  RIME_STRUCT(RimeContext, ctx);
  if (!api->get_context(s, &ctx)) return 0;
  int ok = ctx.menu.num_candidates &&
      xhup_decision(api, s, &last, 0, length, ctx.menu.candidates[0].text);
  api->free_context(&ctx);
  return ok;
}
#include "scale_replay.h"
