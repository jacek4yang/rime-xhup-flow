/* The static fixture is an independent spelling oracle. In a real joint
 * menu require every old spelling to consume all keys, every assigned
 * first choice to stay first, and every visible surface to occur once.
 * A separate read-only process actually selects each legacy mapping. */

#define _POSIX_C_SOURCE 200809L
#include "runtime_module.h"
#include "audit_input.h"
#include "candidate_match.h"
#include "joint_decision.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include <rime_api.h>

#define SEP '\x1f'
#define TEST_MENU_PAGE_SIZE 500
/* 菜单缓冲上界:必须容纳一整页(500 候选)的 SEP 分隔文本。#151 引入
 * completion/组句追加候选后,长尾菜单可达 4100+ 字节(实测 aam = 4101);
 * 旧的 4096 上界在页尾截断最后一条候选(如 阿梅兹林 → 阿梅),人为
 * 制造与既有候选同 text 的"可见重复"(Full Regression run
 * 36318911159 的 230 FAIL 全部源于此,非引擎缺陷)。上界按
 * 500 候选 × 每候选 ≤ 255 字节(UTF-8 词形 + SEP)推得,并预留余量。 */
#define MAX_MENU 131072
#define MAX_LINE 65536

static int failures = 0;
static int checks = 0;

static void report(int ok, const char *name, const char *detail) {
    ++checks;
    if (!ok) {
        ++failures;
        /* 失败才打印完整细节,CI 日志保持可读(§82)。 */
        printf("%s  %s%s%s\n", ok ? "PASS" : "FAIL", name,
               detail ? "  " : "", detail ? detail : "");
    } else {
        printf("%s  %s\n", ok ? "PASS" : "FAIL", name);
    }
}

static RimeApi *rime;

static void type_keys(RimeSessionId session, const char *keys) {
    for (const char *p = keys; *p; ++p) {
        rime->process_key(session, *p, 0);
    }
}

/* 捕获当前菜单:SEP 分隔文本序列写入 buf,返回候选数。 */
static int capture_menu(RimeSessionId session, char *buf, size_t size) {
    int n = 0;
    size_t length = 0;
    buf[0] = '\0';
    RimeCandidateListIterator it = {0};
    if (rime->candidate_list_begin(session, &it)) {
        while (rime->candidate_list_next(&it)) {
            const char *text = it.candidate.text;
            if (n == TEST_MENU_PAGE_SIZE || !text || !*text || strchr(text, SEP) ||
                length + strlen(text) + (n > 0) >= size) {
                fputs("FAIL invalid or truncated audit menu\n", stderr);
                exit(2);
            }
            if (n++) buf[length++] = SEP;
            size_t bytes = strlen(text);
            memcpy(buf + length, text, bytes + 1);
            length += bytes;
        }
        rime->candidate_list_end(&it);
    }
    return n;
}

static int has_commit(RimeSessionId session) {
    RIME_STRUCT(RimeCommit, commit);
    int committed = 0;
    if (rime->get_commit(session, &commit)) {
        committed = 1;
        rime->free_commit(&commit);
    }
    return committed;
}

static void reset_composition(RimeSessionId session) {
    rime->clear_composition(session);
    (void)has_commit(session);
}

static int menu_contains(const char *menu, const char *target) {
    char needle[MAX_MENU];
    snprintf(needle, sizeof(needle), "%c%s%c", SEP, target, SEP);
    char padded[MAX_MENU + 2];
    snprintf(padded, sizeof(padded), "%c%s%c", SEP, menu, SEP);
    return strstr(padded, needle) != NULL;
}

static int menu_rank(const char *menu, const char *target) {
    int rank = 0;
    char copy[MAX_MENU];
    snprintf(copy, sizeof(copy), "%s", menu);
    char *save = NULL;
    int position = 0;
    for (char *tok = strtok_r(copy, "\x1f", &save); tok;
         tok = strtok_r(NULL, "\x1f", &save)) {
        ++position;
        if (strcmp(tok, target) == 0) {
            rank = position;
            break;
        }
    }
    return rank;
}

static int menu_count(const char *menu, const char *target) {
    int count = 0;
    char copy[MAX_MENU];
    snprintf(copy, sizeof(copy), "%s", menu);
    char *save = NULL;
    for (char *tok = strtok_r(copy, "\x1f", &save); tok;
         tok = strtok_r(NULL, "\x1f", &save)) {
        if (strcmp(tok, target) == 0) {
            ++count;
        }
    }
    return count;
}

/* 学习脚本断言 detail 的截断安全构造(code/text 有限长,menu 限 160)。 */
static void make_detail(char *detail, size_t size, const char *code,
                        const char *text, int rank, int count,
                        const char *menu) {
    snprintf(detail, size, "code=%.64s text=%.64s rank=%d count=%d menu=[%.160s]",
             code, text, rank, count, menu);
}

/* 初始化 deployment 并选择 schema;失败返回 0。 */
static int open_session(const char *shared, const char *user_dir,
                        const char *schema_id, RimeSessionId *out) {
    RIME_STRUCT(RimeTraits, traits);
    traits.app_name = "rime.xhup-flow-audit";
    traits.shared_data_dir = shared;
    traits.user_data_dir = user_dir;
    traits.distribution_name = "XHUP-Flow";
    traits.distribution_code_name = "xhup-flow";
    traits.distribution_version = "0";
    xhup_initialize(rime, &traits);
    if (rime->is_maintenance_mode && rime->is_maintenance_mode()) {
        rime->join_maintenance_thread();
    }
    RimeSessionId session = rime->create_session();
    if (!session || !rime->select_schema(session, schema_id)) {
        fprintf(stderr, "无法创建会话或选择 schema %s(%s)\n", schema_id,
                user_dir);
        return 0;
    }
    *out = session;
    return 1;
}

/* 静态保护不变量(全部模式强制;§83 既有哨兵)。 */
static void verify_frozen_sentinels(RimeSessionId session) {
    char menu[MAX_MENU];
    char detail[256];

    reset_composition(session);
    type_keys(session, "uij");
    capture_menu(session, menu, sizeof(menu));
    snprintf(detail, sizeof(detail), "menu=[%.96s]", menu);
    report(menu_rank(menu, "时间") == 1 && menu_rank(menu, "史记") == 2 &&
               menu_rank(menu, "实践") == 3 && menu_rank(menu, "事迹") == 4 &&
               menu_rank(menu, "铈") == 5 && menu_rank(menu, "鼫") == 6,
           "canonical v2 哨兵 uij 精确候选序", detail);
    reset_composition(session);

    type_keys(session, "uijm");
    capture_menu(session, menu, sizeof(menu));
    snprintf(detail, sizeof(detail), "menu=[%.96s]", menu);
    report(menu_rank(menu, "时间") == 1, "冻结哨兵 uijm → 时间 top1", detail);
    reset_composition(session);

    type_keys(session, "uj");
    capture_menu(session, menu, sizeof(menu));
    snprintf(detail, sizeof(detail), "menu=[%.96s]", menu);
    report(!menu_contains(menu, "时间"), "冻结哨兵 uj 不含 时间", detail);
    reset_composition(session);

    type_keys(session, "ujm");
    capture_menu(session, menu, sizeof(menu));
    snprintf(detail, sizeof(detail), "menu=[%.96s]", menu);
    report(!menu_contains(menu, "时间"), "冻结哨兵 ujm 不含 时间", detail);
    reset_composition(session);

    type_keys(session, "q");
    capture_menu(session, menu, sizeof(menu));
    snprintf(detail, sizeof(detail), "menu=[%.96s]", menu);
    report(menu_rank(menu, "去") == 1, "冻结哨兵 q → 去", detail);
    reset_composition(session);

    type_keys(session, "wo");
    capture_menu(session, menu, sizeof(menu));
    snprintf(detail, sizeof(detail), "menu=[%.96s]", menu);
    report(menu_rank(menu, "我") == 1, "冻结哨兵 wo → 我", detail);
    reset_composition(session);

    type_keys(session, "jqu");
    capture_menu(session, menu, sizeof(menu));
    snprintf(detail, sizeof(detail), "menu=[%.96s]", menu);
    report(menu_rank(menu, "就是") == 1, "冻结哨兵 jqu → 就是", detail);
    reset_composition(session);
}

/* 把 manifest 菜单字段(| 分隔)转换为 SEP 分隔格式。 */
static void menu_field_to_sep(const char *field, char *buf, size_t size) {
    size_t out = 0;
    for (const char *p = field; *p && out + 1 < size; ++p) {
        buf[out++] = (*p == '|') ? SEP : *p;
    }
    buf[out] = '\0';
}

/* 检查菜单内可见重复:同一文本出现 > 1 次。 */
static int menu_has_duplicate(const char *menu) {
    char copy[MAX_MENU];
    snprintf(copy, sizeof(copy), "%s", menu);
    char *save = NULL;
    char *seen[512];
    int n = 0;
    for (char *tok = strtok_r(copy, "\x1f", &save); tok && n < 512;
         tok = strtok_r(NULL, "\x1f", &save)) {
        for (int i = 0; i < n; ++i) {
            if (strcmp(seen[i], tok) == 0) {
                return 1;
            }
        }
        seen[n++] = tok;
    }
    return 0;
}

static int run_baseline_capture(const char *shared, const char *static_dir,
                                const char *manifest, const char *capture_out) {
    FILE *f = fopen(manifest, "r");
    FILE *cap = fopen(capture_out, "w");
    if (!f || !cap) {
        fprintf(stderr, "无法打开 %s / %s\n", manifest, capture_out);
        return 2;
    }
    RimeSessionId session;
    if (!open_session(shared, static_dir, "xhup_flow_static", &session)) {
        return 2;
    }
    char line[MAX_LINE];
    char menu[MAX_MENU], expected[MAX_MENU];
    char detail[2 * MAX_MENU];
    long codes = 0, mismatches = 0;
    while (fgets(line, sizeof(line), f)) {
        size_t len = strlen(line);
        while (len && (line[len - 1] == '\n' || line[len - 1] == '\r')) {
            line[--len] = '\0';
        }
        if (line[0] == '#' || line[0] == '\0') {
            continue;
        }
        char *tab = strchr(line, '\t');
        if (!tab) {
            continue;
        }
        *tab = '\0';
        menu_field_to_sep(tab + 1, expected, sizeof(expected));

        reset_composition(session);
        type_keys(session, line);
        capture_menu(session, menu, sizeof(menu));
        ++codes;
        fprintf(cap, "%s\t%s\n", line, menu);
        if (strcmp(menu, expected) != 0) {
            ++mismatches;
            snprintf(detail, sizeof(detail),
                     "code=%s manifest=[%.128s] static=[%.128s]", line,
                     expected, menu);
            report(0, "STATIC == manifest", detail);
        }
    }
    int io_error = ferror(f) || ferror(cap);
    if (fclose(f)) io_error = 1;
    if (fclose(cap)) io_error = 1;
    if (io_error) report(0, "capture file I/O", NULL);
    rime->destroy_session(session);
    rime->finalize();
    printf("----\nbaseline-capture(STATIC):%ld codes,manifest 不一致 %ld\n",
           codes, mismatches);
    return mismatches == 0 ? 0 : 1;
}

/* Read the shipped assignment tables independently of the Lua scorer. */
typedef struct { char code[10], text[256]; } Assignment;
static Assignment protected[4096];
static size_t nprotected;
static XhupDecision last;

static int compare_codes(const void *a, const void *b) {
    return strcmp(((const Assignment *)a)->code, ((const Assignment *)b)->code);
}
static void read_assignments(const char *dir, const char *table, size_t count) {
    char path[4096], line[1024];
    if (snprintf(path, sizeof(path), "%s/xhup_flow_%s.dict.yaml", dir, table) >= (int)sizeof(path)) exit(2);
    FILE *file = fopen(path, "r");
    if (!file) exit(2);
    size_t initial = nprotected;
    while (fgets(line, sizeof(line), file)) {
        if (!strchr(line, '\t')) continue;
        if (nprotected >= sizeof(protected) / sizeof(*protected)) exit(2);
        Assignment *assignment = &protected[nprotected++];
        if (sscanf(line, "%255[^\t]\t%9[a-z]\t", assignment->text, assignment->code) != 2) exit(2);
    }
    if (ferror(file) || fclose(file) || nprotected - initial != count) exit(2);
}
static void init_assignments(const char *dir) {
    read_assignments(dir, "shortcuts", 26);
    read_assignments(dir, "fixed_first_shortcuts", 2933);
    qsort(protected, nprotected, sizeof(*protected), compare_codes);
    for (size_t i = 1; i < nprotected; ++i)
        if (!compare_codes(&protected[i-1], &protected[i])) exit(2);
}

/* Bulk assignment is confined to exhaustive end-state checks. The live typing,
 * editing and selection suites still send individual process_key events. */
static int query_exact(RimeSessionId session, const char *code, char *menu) {
    reset_composition(session);
    if (!xhup_assign_input(session, code) || has_commit(session)) return 0;
    int count = capture_menu(session, menu, MAX_MENU);
    const char *raw = rime->get_input(session);
    if (!count || !raw || strcmp(raw, code)) return 0;
    char *end = strchr(menu, SEP);
    if (end) *end = 0;
    int valid = xhup_decision(rime, session, &last, 0, strlen(code), menu);
    if (end) *end = SEP;
    return valid;
}
static int full_span(RimeSessionId session, const char *target, int rank) {
    XhupCandidateMatch range;
    return rank > 0 && xhup_candidate_match(session, target, TEST_MENU_PAGE_SIZE, &range) &&
           range.complete_rank == rank-1 && range.text_rank == range.complete_rank;
}

static int select_full(RimeSessionId session, const char *text, int rank) {
    RIME_STRUCT(RimeCommit, commit);
    if (!rime->select_candidate(session, (size_t)rank-1) || !rime->get_commit(session, &commit)) return 0;
    int ok = commit.text && !strcmp(commit.text, text);
    rime->free_commit(&commit);
    const char *raw = rime->get_input(session);
    if (!ok || (raw && *raw) || has_commit(session)) return 0;
    RIME_STRUCT(RimeContext, ctx);
    if (!rime->get_context(session, &ctx)) return 0;
    ok = !ctx.composition.length && !ctx.menu.num_candidates;
    rime->free_context(&ctx);
    return ok;
}

static int audit_static(const char *shared, const char *dir, const char *manifest,
                        const char *capture, int select_all) {
    FILE *source = fopen(manifest, "r"), *oracle = capture ? fopen(capture, "r") : NULL;
    char line[MAX_LINE], saved[MAX_LINE], expected[MAX_MENU], menu[MAX_MENU];
    if (!source || (capture && !oracle)) return 2;
    init_assignments(dir);
    RimeSessionId session;
    if (!open_session(shared, dir, "xhup_flow", &session)) return 2;
    if (select_all) {
        if (!query_exact(session, "q", menu)) return 2;
        char status[64] = "";
        rime->get_property(session, "xhup_flow_learning_status", status, sizeof(status));
        if (strcmp(status, "off")) {
            fputs("FAIL selection audit requires an isolated learning-off deployment\n", stderr);
            return 2;
        }
    }
    const char *phase = select_all ? "selected" : capture ? "clean" : "learned";
    long codes = 0, mappings = 0, violations = 0, duplicates = 0, lost = 0, changes = 0, obligations = 0;
    int state;
    while ((state = audit_row(source, line, 1)) == 1) {
        char *field = strchr(line, '\t');
        *field++ = 0;
        menu_field_to_sep(field, expected, sizeof(expected));
        if (oracle) {
            if (audit_row(oracle, saved, 0) != 1) return 2;
            char *previous = strchr(saved, '\t');
            *previous++ = 0;
            if (strcmp(saved, line) || strcmp(previous, expected)) return 2;
        }
        ++codes;
        if (!query_exact(session, line, menu)) {
            report(0, "missing live joint result", line);
            continue;
        }
        if (menu_has_duplicate(menu)) {
            ++duplicates;
            report(0, "duplicate joint result", line);
        }
        Assignment key = {0};
        if (strlen(line) >= sizeof(key.code)) return 2;
        strcpy(key.code, line);
        const Assignment *fixed = bsearch(&key, protected, nprotected, sizeof(*protected), compare_codes);
        if (fixed) {
            ++obligations;
            if (menu_rank(expected, fixed->text) != 1 || menu_rank(menu, fixed->text) != 1) {
                report(0, "protected first choice moved", line);
                ++violations;
            }
        }
        int old_rank = 0;
        char *save = NULL;
        for (char *word = strtok_r(expected, "\x1f", &save); word; word = strtok_r(NULL, "\x1f", &save)) {
            ++mappings;
            ++old_rank;
            if (select_all && old_rank > 1 && !query_exact(session, line, menu)) {
                report(0, "lost query before selection", line);
                ++lost;
                continue;
            }
            int rank = menu_rank(menu, word);
            if (!full_span(session, word, rank) || (select_all && !select_full(session, word, rank))) {
                ++lost;
                printf("FAIL legacy mapping %s\t%s\trank=%d\n", line, word, rank);
            } else if (rank != old_rank && !select_all) {
                ++changes;
                printf("RANK\t%s\t%s\t%s\t%d\t%d\n", phase, line, word, old_rank, rank);
            }
        }
    }
    if (state < 0 || !codes || !mappings || fclose(source) ||
        (oracle && (audit_row(oracle, saved, 0) != 0 || fclose(oracle)))) return 2;
    verify_frozen_sentinels(session);
    rime->destroy_session(session);
    rime->finalize();
    printf("STATIC %s codes=%ld mappings=%ld protected=%ld lost=%ld violations=%ld duplicates=%ld changed=%ld\n",
           phase, codes, mappings, obligations, lost, violations, duplicates, changes);
    return failures || lost || violations || duplicates;
}

static int run_learning(const char *shared, const char *user_dir,
                        const char *script) {
    FILE *f = fopen(script, "r");
    if (!f) {
        fprintf(stderr, "无法打开 script %s\n", script);
        return 2;
    }
    RimeSessionId session;
    if (!open_session(shared, user_dir, "xhup_flow", &session)) {
        return 2;
    }
    char line[MAX_LINE];
    char menu[MAX_MENU];
    char detail[MAX_MENU + 128];
    while (fgets(line, sizeof(line), f)) {
        size_t len = strlen(line);
        while (len && (line[len - 1] == '\n' || line[len - 1] == '\r')) {
            line[--len] = '\0';
        }
        if (line[0] == '#' || line[0] == '\0') {
            continue;
        }
        char *save = NULL;
        char *action = strtok_r(line, " \t", &save);
        if (!action) {
            continue;
        }
        if (strcmp(action, "type") == 0) {
            char *code = strtok_r(NULL, " \t", &save);
            if (!code) {
                continue;
            }
            reset_composition(session);
            type_keys(session, code);
        } else if (strcmp(action, "commit-text") == 0) {
            char *code = strtok_r(NULL, " \t", &save);
            char *text = strtok_r(NULL, " \t", &save);
            if (!code || !text) { report(0, "commit-text 参数", "missing code/text"); continue; }
            reset_composition(session);
            type_keys(session, code);
            capture_menu(session, menu, sizeof(menu));
            int rank = menu_rank(menu, text);
            if (rank < 1 || !rime->select_candidate(session, rank - 1)) {
                report(0, "commit-text 目标可选择", text);
                continue;
            }
            RIME_STRUCT(RimeCommit, committed);
            if (!rime->get_commit(session, &committed)) {
                report(0, "commit-text 目标实际提交", text);
                continue;
            }
            report(committed.text && !strcmp(committed.text, text), "commit-text 精确上屏", text);
            rime->free_commit(&committed);
            const char *remaining = rime->get_input(session);
            report(!remaining || !*remaining, "commit-text 完整消费输入", code);
            report(!has_commit(session), "commit-text 无重复提交", text);
        } else if (strcmp(action, "commit") == 0) {
            char *code = strtok_r(NULL, " \t", &save);
            char *rank_str = strtok_r(NULL, " \t", &save);
            if (!code || !rank_str) {
                continue;
            }
            reset_composition(session);
            type_keys(session, code);
            int rank = atoi(rank_str);
            if (rank < 1) {
                rank = 1;
            }
            if (!rime->select_candidate(session, rank - 1)) {
                snprintf(detail, sizeof(detail), "code=%s rank=%d", code, rank);
                report(0, "commit select_candidate", detail);
            }
            /* 取走 commit 事件。 */
            (void)has_commit(session);
        } else if (strcmp(action, "check") == 0) {
            char *code = strtok_r(NULL, " \t", &save);
            char *text = strtok_r(NULL, " \t", &save);
            char *expectation = strtok_r(NULL, " \t", &save);
            if (!code || !text || !expectation) {
                continue;
            }
            reset_composition(session);
            type_keys(session, code);
            capture_menu(session, menu, sizeof(menu));
            int rank = menu_rank(menu, text);
            int count = menu_count(menu, text);
            int ok = 0;
            if (strcmp(expectation, "first") == 0) {
                ok = rank == 1;
            } else if (strcmp(expectation, "contains") == 0) {
                ok = rank > 0;
            } else if (strcmp(expectation, "absent") == 0) {
                ok = rank == 0;
            } else if (strcmp(expectation, "count=1") == 0) {
                ok = count == 1;
            } else {
                ok = 0;
            }
            make_detail(detail, sizeof(detail), code, text, rank, count, menu);
            report(ok, expectation, detail);
            reset_composition(session);
        }
    }
    fclose(f);
    verify_frozen_sentinels(session);
    rime->destroy_session(session);
    rime->finalize();
    printf("----\n学习会话完成,%d 项检查,%d 项失败\n", checks, failures);
    return failures == 0 ? 0 : 1;
}

/* ── 模式:sentence(组句审计) ──
 *
 * sentences 行:`码\t期望句子文本`。
 * 输入完整码,断言菜单包含期望句子(报告名次;无静态 exact 候选时
 * 通常应为 Flow 输出的 rank 1)。
 */
static int run_sentence(const char *shared, const char *dir,
                        const char *sentences) {
    FILE *f = fopen(sentences, "r");
    if (!f) {
        fprintf(stderr, "无法打开 sentences %s\n", sentences);
        return 2;
    }
    RimeSessionId session;
    if (!open_session(shared, dir, "xhup_flow", &session)) {
        return 2;
    }
    char line[MAX_LINE];
    char menu[MAX_MENU];
    char detail[MAX_MENU + 128];
    while (fgets(line, sizeof(line), f)) {
        size_t len = strlen(line);
        while (len && (line[len - 1] == '\n' || line[len - 1] == '\r')) {
            line[--len] = '\0';
        }
        if (line[0] == '#' || line[0] == '\0') {
            continue;
        }
        char *tab = strchr(line, '\t');
        if (!tab) {
            continue;
        }
        *tab = '\0';
        const char *code = line;
        const char *expected = tab + 1;
        reset_composition(session);
        type_keys(session, code);
        capture_menu(session, menu, sizeof(menu));
        int rank = menu_rank(menu, expected);
        int count = menu_count(menu, expected);
        make_detail(detail, sizeof(detail), code, expected, rank, count, menu);
        report(count == 1 && rank > 0, "句子候选", detail);
        /* 组合必须保持活动(无 auto commit)。 */
        report(!has_commit(session), "句子无 auto commit", code);
        reset_composition(session);
    }
    fclose(f);
    verify_frozen_sentinels(session);
    rime->destroy_session(session);
    rime->finalize();
    printf("----\n组句审计完成,%d 项检查,%d 项失败\n", checks, failures);
    return failures == 0 ? 0 : 1;
}

/* ── 模式:contains-manifest(大规模可达性审计) ──
 * 每行 `码<TAB>目标文本`；逐项查询真实菜单，要求目标恰出现一次且无
 * auto commit。成功项不逐条打印，避免 6 万行 CI 噪声。
 */
static int run_contains_manifest(const char *shared, const char *dir,
                                 const char *manifest) {
    FILE *f = fopen(manifest, "r");
    if (!f) {
        fprintf(stderr, "无法打开 reachability manifest %s\n", manifest);
        return 2;
    }
    RimeSessionId session;
    if (!open_session(shared, dir, "xhup_flow", &session)) {
        return 2;
    }
    char line[MAX_LINE], menu[MAX_MENU], detail[MAX_MENU + 128];
    long rows = 0, missing = 0, duplicates = 0, auto_commits = 0;
    clock_t start = clock();
    while (fgets(line, sizeof(line), f)) {
        size_t len = strlen(line);
        while (len && (line[len - 1] == '\n' || line[len - 1] == '\r')) {
            line[--len] = '\0';
        }
        if (line[0] == '#' || line[0] == '\0') {
            continue;
        }
        char *tab = strchr(line, '\t');
        if (!tab) {
            continue;
        }
        *tab = '\0';
        const char *code = line;
        const char *expected = tab + 1;
        if (!query_exact(session, code, menu)) {
            ++failures;
            printf("FAIL missing live joint result for %s\n", code);
            continue;
        }
        int count = menu_count(menu, expected);
        int rank = menu_rank(menu, expected);
        ++rows;
        ++checks;
        if (count == 0 || !full_span(session, expected, rank)) {
            ++missing;
            ++failures;
            make_detail(detail, sizeof(detail), code, expected, rank, count, menu);
            printf("FAIL  reachability missing  %s\n", detail);
        } else if (count > 1 || menu_has_duplicate(menu)) {
            ++duplicates;
            ++failures;
            make_detail(detail, sizeof(detail), code, expected, rank, count, menu);
            printf("FAIL  reachability duplicate  %s\n", detail);
        }
        ++checks;
        if (has_commit(session)) {
            ++auto_commits;
            ++failures;
            printf("FAIL  reachability auto commit  code=%.64s text=%.64s\n",
                   code, expected);
        }
    }
    fclose(f);
    verify_frozen_sentinels(session);
    rime->destroy_session(session);
    rime->finalize();
    double elapsed = (double)(clock() - start) / CLOCKS_PER_SEC;
    printf("----\nREACH rows=%ld missing=%ld duplicates=%ld early=%ld seconds=%.2f\n",
           rows, missing, duplicates, auto_commits, elapsed);
    return failures == 0 ? 0 : 1;
}

int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr,
                "用法: %s <mode> <shared> [args...]\n"
                "  mode baseline-capture <shared> <static_dir> <manifest> <capture_out>\n"
                "  mode baseline-compare <shared> <flow_dir> <manifest> <capture_in>\n"
                "  mode static-baseline-learned <shared> <flow_dir> <manifest>\n"
                "  mode learning <shared> <user_dir> <script>\n"
                "  mode sentence <shared> <dir> <sentences>\n"
                "  mode contains-manifest <shared> <dir> <manifest>\n",
                argv[0]);
        return 2;
    }
    const char *requested = argv[1];
    int comparison = !strcmp(requested, "baseline-compare");
    int manifest_mode = comparison || !strcmp(requested, "baseline-capture") ||
        !strcmp(requested, "static-baseline-learned") || !strcmp(requested, "select-manifest") || !strcmp(requested, "sentence") ||
        !strcmp(requested, "contains-manifest");
    if (manifest_mode && argc >= (comparison ? 6 : 5) &&
        !audit_inputs(argv[4], comparison ? argv[5] : NULL)) {
        fputs("FAIL incomplete/malformed/misaligned audit inputs\n", stderr);
        return 2;
    }
    rime = rime_get_api();
    if (!rime) {
        fprintf(stderr, "无法获取 Rime API\n");
        return 2;
    }
    const char *mode = argv[1];
    const char *shared = argv[2];
    if (strcmp(mode, "baseline-capture") == 0 && argc == 6) {
        int result = run_baseline_capture(shared, argv[3], argv[4], argv[5]);
        return audit_status(result, failures);
    }
    if (strcmp(mode, "baseline-compare") == 0 && argc == 6) {
        int result = audit_static(shared, argv[3], argv[4], argv[5], 0);
        return audit_status(result, failures);
    }
    if ((!strcmp(mode, "static-baseline-learned") || !strcmp(mode, "select-manifest")) && argc == 5) {
        int result = audit_static(shared, argv[3], argv[4], NULL, !strcmp(mode, "select-manifest"));
        return audit_status(result, failures);
    }
    if (strcmp(mode, "learning") == 0 && argc == 5) {
        int result = run_learning(shared, argv[3], argv[4]);
        return audit_status(result, failures);
    }
    if (strcmp(mode, "sentence") == 0 && argc == 5) {
        int result = run_sentence(shared, argv[3], argv[4]);
        return audit_status(result, failures);
    }
    if (strcmp(mode, "contains-manifest") == 0 && argc == 5) {
        int result = run_contains_manifest(shared, argv[3], argv[4]);
        return audit_status(result, failures);
    }
    fprintf(stderr, "未知模式或参数不足: %s\n", mode);
    return 2;
}
