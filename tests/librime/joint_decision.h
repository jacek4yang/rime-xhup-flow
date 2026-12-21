#ifndef XHUP_JOINT_DECISION_H
#define XHUP_JOINT_DECISION_H
#include <rime_api.h>
#include <stdio.h>
#include <string.h>

/* Compare the producing query with the displayed head. No property contains
 * the raw input. A previous successful query must never satisfy this check. */
typedef struct {
  unsigned long serial;
  size_t start, length, end;
  char origin[24];
  char text[2048];
} XhupDecision;

static int xhup_decision(RimeApi *api, RimeSessionId s, XhupDecision *last,
                         size_t start, size_t length, const char *head) {
  char value[2200] = "";
  XhupDecision d = {0};
  if (!api->get_property(s, "xhup_flow_decision", value, sizeof(value)) ||
      sscanf(value, "%lu|%zu|%zu|%zu|%23[^|]|%2047[^\n]",
             &d.serial, &d.start, &d.length, &d.end, d.origin, d.text) != 6 ||
      d.serial <= last->serial || d.start != start || d.length != length ||
      d.end <= start || d.end > start + length || !head || strcmp(d.text, head) ||
      (strcmp(d.origin, "lattice") && strcmp(d.origin, "exact") &&
       strcmp(d.origin, "lexical") && strcmp(d.origin, "learned"))) return 0;
  *last = d;
  return 1;
}
#endif
