// Historical control only. Require a genuine lattice Phrase at the chosen rank.
#include <rime_api.h>
#include <rime/context.h>
#include <rime/service.h>
#include <rime/candidate.h>
#include <cstdio>
#include <cstring>

int main(int argc, char** argv) {
  if (argc != 3) return 2;
  auto* api = rime_get_api();
  RIME_STRUCT(RimeTraits, traits);
  traits.user_data_dir = argv[1];
  traits.shared_data_dir = argv[2];
  traits.app_name = "rime.xhup-historical";
  traits.min_log_level = 2;
  traits.log_dir = "";
  api->setup(&traits);
  api->initialize(&traits);
  int ok = 1;
  for (int enabled : {0, 1}) {
    auto s = api->create_session();
    if (!s || !api->select_schema(s, "xhup_flow")) return 2;
    api->set_option(s, "joint_decoder", enabled);
    for (char key : std::string("dnirx")) ok &= !!api->process_key(s, key, 0);
    {
      auto session = rime::Service::instance().GetSession(s);
      const auto& parts = session->context()->composition();
      if (parts.empty()) return 2;
      auto head = rime::Candidate::GetGenuineCandidate(parts.back().GetCandidateAt(0));
      if (!head) return 2;
      std::printf("v2.1.0 joint=%d genuine=%s span=%zu..%zu first=%s\n", enabled,
                  head->type().c_str(), head->start(), head->end(), head->text().c_str());
      bool chosen = head->type() == "phrase" && head->start() == 0 &&
                    head->end() == 5 && head->text() == "的你";
      ok &= enabled ? chosen : head->text() != "的你";
    }
    if (enabled) {
      RIME_STRUCT(RimeCommit, c);
      ok &= api->process_key(s, ' ', 0) && api->get_commit(s, &c);
      ok &= c.text && !std::strcmp(c.text, "的你");
      if (c.text) api->free_commit(&c);
    }
    api->destroy_session(s);
  }
  api->finalize();
  return ok ? 0 : 1;
}
