dofile("tests/lua/runtime_path.lua")
local search = require("xhup_flow.joint_decoder")
local checks = 0
local function check(ok, message) assert(ok, message); checks = checks + 1 end
local function edge(keys, text, score)
  return { keys = keys, text = text, lexical = score, source = "fixture" }
end
local lexicon = {
  edge("a", "甲", -4), edge("ab", "乙", -2), edge("bc", "丙", -2),
  edge("c", "丁", -4), edge("d", "戊", -2),
}
local function provider(raw, entries)
  return function(start)
    local result = {}
    for _, item in ipairs(entries or lexicon) do
      if raw:sub(start + 1, start + #item.keys) == item.keys then result[#result + 1] = item end
    end
    return result
  end
end
local function describe(raw, result, finish)
  local paths = {}
  for _, node in ipairs(result.paths) do
    if node.finish == finish then paths[#paths + 1] = search.describe(raw, node, 5) end
  end
  return paths
end
local result = search.search("abcd", provider("abcd"), function(previous, next_edge)
  return previous and previous.text == "丙" and next_edge.text == "戊" and 8 or 0
end)
local full = describe("abcd", result, 4)
check(#full == 2, "overlapping 1+2 and 2+1 boundaries both survive")
check(full[1].text == "甲丙戊" and full[2].text == "乙丁戊", "later context may rescue a competing boundary")
check(full[1].lexical == -8 and full[1].context == 8 and full[1].score == 0, "score components remain auditable")
check(full[1].preedit == "a bc d" and full[1].start == 5 and full[1].finish == 9, "display separators never consume raw keys")
check(full[1].spans[2].start == 6 and full[1].spans[2].finish == 8, "each key span uses original offsets")
check(table.concat(full[1].words, "/") == "甲/丙/戊" and full[1].remaining == "", "word boundaries and complete consumption")
for tail = 1, search.max_pending do
  local raw = "abcd" .. string.rep("z", tail)
  local pending = describe(raw, search.search(raw, provider(raw)), 4)
  check(#pending == 2 and pending[1].remaining == string.rep("z", tail), "incomplete suffix preserves complete frontier")
end
local ambiguous = { edge("a", "甲", -1), edge("b", "乙", -1), edge("bc", "丙", -1) }
local pending = describe("ab", search.search("ab", provider("ab", ambiguous)), 1)
check(#pending == 1 and pending[1].text == "甲" and pending[1].remaining == "b", "a complete alternative does not erase a pending boundary")
local many = {}
for i = 1, search.beam_width + 5 do many[i] = edge("a", tostring(i), -i) end
local bounded = describe("a", search.search("a", provider("a", many)), 1)
check(#bounded == search.beam_width and bounded[1].text == "1" and bounded[#bounded].text == "8", "beam retains the highest scoring lexical alternatives")
-- Late arrivals replace future beams; retained ancestors must never be recycled.
local replacements = { edge("b", "尾", 0), edge("c", "终", 0) }
for i = 1, search.beam_width + 5 do
  replacements[#replacements + 1] = edge("a", "字" .. i, i)
  replacements[#replacements + 1] = edge("ab", "旧" .. i, i - 100)
end
local replaced = search.search("abc", provider("abc", replacements))
-- An older translation may still hold its paths while another query runs.
local next_input = string.rep("b", search.max_input)
search.search(next_input, provider(next_input, {edge("b", "新", -1)}))
for finish = 1, 3 do
  local retained = describe("abc", replaced, finish)
  for rank = 1, search.beam_width do
    local value = search.beam_width + 6 - rank
    local suffix = finish == 3 and "尾终" or (finish == 2 and "尾" or "")
    check(retained[rank].text == "字" .. value .. suffix
      and retained[rank].score == value and retained[rank].node.count == finish,
      "beam replacement preserves ancestor text, score and edge count")
  end
end
do
  local entries = {edge("b", "尾", 0), edge("c", "甲终", 0), edge("c", "乙终", 0)}
  for i = 1, search.beam_width do entries[#entries + 1] = edge("a", "字" .. i, i) end
  local paths = describe("abc", search.search("abc", provider("abc", entries), function(previous, current)
    if previous and previous.text == "字8" then return math.huge end
    if previous and previous.text == "尾" then return current.text == "乙终" and 100 or -100 end
    return 0
  end), 3)
  check(paths[1].text == "字7尾乙终" and paths[1].score == 107,
    "shared predecessor scores remain specific to the current edge")
  for _, path in ipairs(paths) do
    check(not path.text:find("字8", 1, true), "nonfinite transitions never enter retained paths")
  end
end
local ties = { edge("ab", "词", -2), edge("a", "字", -1), edge("b", "符", -1) }
local tied = describe("ab", search.search("ab", provider("ab", ties)), 2)
check(tied[1].text == "词" and tied[2].text == "字符", "equal scores prefer fewer edges deterministically")
do
  -- A full beam must keep the earliest offers among equal score/edge count.
  -- A later equal score with fewer edges is still allowed to replace one.
  local same = {}
  for i = 1, search.beam_width + 2 do same[i] = edge("a", "同" .. i, -1) end
  local equal_runs = describe("a", search.search("a", provider("a", same)), 1)
  check(#equal_runs == search.beam_width, "equal scores do not enlarge the beam")
  for i, path in ipairs(equal_runs) do
    check(path.text == "同" .. i and path.tie == i, "exact tie preserves original offer order")
  end
  local routes = {edge("a", "甲", 0), edge("b", "乙", 0),
    edge("abc", "简", 0), edge("d", "终", 0)}
  for i = 1, search.beam_width + 2 do routes[#routes + 1] = edge("cd", "尾" .. i, 0) end
  local end_paths = describe("abcd", search.search("abcd", provider("abcd", routes)), 4)
  check(end_paths[1].text == "简终" and end_paths[1].node.count == 2
    and end_paths[1].tie > end_paths[2].tie,
    "a later equal score with fewer edges replaces an earlier path in a full beam")
  check(end_paths[#end_paths].text == "甲乙尾" .. (search.beam_width - 1),
    "equal score and count do not evict earlier offers from a full beam")
end
do
  local overflow = {edge("a", "大", 1e308), edge("b", "溢", 1e308), edge("ab", "稳", 0)}
  local paths = describe("ab", search.search("ab", provider("ab", overflow)), 2)
  check(#paths == 1 and paths[1].text == "稳",
    "summing finite positive terms can overflow and must not enter the beam")
  local underflow = {edge("a", "低", -1e308), edge("b", "溢", -1e308), edge("ab", "稳", 0)}
  paths = describe("ab", search.search("ab", provider("ab", underflow)), 2)
  check(#paths == 1 and paths[1].text == "稳",
    "summing finite negative terms can overflow and must not enter the beam")
end
local bad = { edge("a", "无效", 0/0), edge("a", "无穷", math.huge), edge("b", "错码", 100), edge("", "空", 100), edge("a", "有效", -1) }
local valid = describe("a", search.search("a", function() return bad end), 1)
check(#valid == 1 and valid[1].text == "有效", "invalid weights and nonmatching or empty edges cannot enter a path")
local long = string.rep("a", search.max_input)
local maximum = describe(long, search.search(long, provider(long, {edge("a", "甲", -1)})), #long)
check(#maximum == 1 and maximum[1].score == -search.max_input and maximum[1].finish == 5 + #long, "maximum length has bounded complete consumption")
for _, raw in ipairs({"", long .. "a", "a b", "a1"}) do
  local unsupported = search.search(raw, function() error("unsupported input must not query storage") end)
  check(unsupported.reason == "unsupported_input" and #unsupported.paths == 0, "unsupported input is explicit")
end
DictEntry = function()
  return {code={push=function(self, id) self[#self + 1] = id end}}
end
local function native_entry(text, id, weight)
  return { text = text, weight = weight or -1, code = { id, print = function() return tostring(id) end } }
end
local function dictionary(rows)
  local decoded = {}
  for spelling, items in pairs(rows) do
    for _, item in ipairs(items) do
      local id = tonumber(item.code:print())
      assert(item.code:print() == items[1].code:print(), "a native spelling has one ID")
      if id then
        assert(not decoded[id] or decoded[id] == spelling, "native IDs are unique per spelling")
        decoded[id] = spelling
      end
    end
  end
  local current
  return {
    dict = {decode = function(_, code)
      local result = {}
      for _, id in ipairs(code) do
        if not decoded[id] then return {} end
        result[#result + 1] = decoded[id]
      end
      return result
    end},
    dict_lookup = function(_, code, predictive)
      assert(not predictive, "lexical edges must be exact")
      current = rows[code] or {}
    end,
    iter_dict = function()
      local i = 0
      return function() i = i + 1; return current[i] end
    end,
  }
end
local native = dictionary({
  jq = {native_entry("就", 3)}, qu = {native_entry("去", 5)},
  jqui = {native_entry("就是", 7)}, nihc = {native_entry("你好", 11)},
  niha = {native_entry("你好", 99, 10)},
  ni = {native_entry("你", 13)}, hc = {native_entry("好", 17)},
})
local aliases = dictionary({
  j = {native_entry("就", 1)}, jqu = {native_entry("就是", 2)},
  nihc = {native_entry("你好", 4)}, ab = {native_entry("你你", 6)},
})
local reverse_map = {["就"]="jq!3!-1", ["就是"]="jqui!7!-1",
  ["你好"]="niha!99!10", ["你"]="ni!13!-1", ["好"]="hc!17!-1"}
local reverse = { lookup = function(_, text) return reverse_map[text] or "" end }
local lengths = {jq="\2\4", qu="\2", ni="\2\4", hc="\2"}
local raw = "jqunihc"
local lookup = search.lexicon(raw, native, aliases, reverse, lengths, function() return -1 end)
local mixed = describe(raw, search.search(raw, lookup), #raw)
check(mixed[1].text == "就是你好" and mixed[1].preedit == "jqu nihc", "legal alias and canonical word compose")
check(table.concat(mixed[1].codes, ",") == "7,11", "aliases resolve native IDs without replacing an exact canonical route")
check(mixed[1].sources[1] == "static_alias" and mixed[1].sources[2] == "canonical", "source provenance distinguishes alias resolution")
do
  local selected = mixed[1]
  local records = {
    ["jqui nihc \t就是你好"] = {text="就是你好", custom_code="jqui nihc ",
      remaining_code_length=0, commit_count=2, weight=1},
  }
  local learned = {lookup_words=function(_, prefix)
    return {iter=function()
      local row = records[prefix]
      return function() local result = row; row = nil; return result end
    end}
  end}
  check(search.user_reward(selected, learned) > 0,
    "mixed alias learning reads canonical native syllables, not typed keys or another homophone route")
  records["jqui nihc \t就是你好"].commit_count = 0
  check(search.user_reward(selected, learned) == 0, "uncommitted records cannot personalize a path")
  local missing = {codes={7,11}, text=selected.text, score=selected.score}
  check(not pcall(search.user_reward, missing, learned), "missing canonical metadata fails closed")
end
do
  local memo = search.readonly_cache(native, aliases, reverse)
  local function signature(input, cache)
    local resolve, stats = search.lexicon(input, native, aliases, reverse, lengths,
      function() return -1 end, cache)
    local result = {}
    for _, node in ipairs(search.search(input, resolve).paths) do
      local path = search.describe(input, node)
      result[#result + 1] = table.concat({ path.finish, path.score, path.tie, path.text,
        path.preedit, table.concat(path.codes, ","), path.canonical_key, path.remaining }, "|")
    end
    return table.concat(result, "\n"), stats
  end
  for _, input in ipairs({"jqunihc", "jqunih", "jqunhc", "jqunihc", "abqu", "jqunihc"}) do
    check(signature(input, memo) == signature(input), "append/backspace/edit preserves cold paths and native IDs")
  end
  local _, warm = signature("jqunihc", memo)
  check(warm.lookups == 0, "repeated immutable lookups require no native dictionary calls")
  local replacement = dictionary({ jqui = {native_entry("就是", 77)} })
  check(not pcall(search.lexicon, "jqu", replacement, aliases, reverse, lengths,
    function() return -1 end, memo), "schema dictionary replacement rejects old cached IDs")
  local replacement_reverse = { lookup = function(_, text)
    return text == "就是" and "jqui!77!-1" or ""
  end }
  check(not pcall(search.lexicon, "jqu", native, aliases, replacement_reverse, lengths,
    function() return -1 end, memo), "projection replacement rejects old cached records")
  local resolve = search.lexicon("jqu", replacement, aliases, replacement_reverse, lengths,
    function() return -1 end, search.readonly_cache(replacement, aliases, replacement_reverse))
  local changed = describe("jqu", search.search("jqu", resolve), 3)
  check(changed[1].text == "就是" and changed[1].codes[1] == 77, "new schema uses its own syllable IDs")
end

for _, invalid in ipairs({"jqui!77!-1", "zz!7!-1", "jqui!7!1e999", "jqui"}) do
  local projection = {lookup = function(_, text)
    return text == "就是" and invalid or reverse:lookup(text)
  end}
  local resolve = search.lexicon("jqu", native, aliases, projection, lengths, function() return -1 end)
  check(not pcall(search.search, "jqu", resolve),
    "stale IDs, mismatched spellings and malformed weights cannot produce native candidates")
end

do
  local rows = {}
  for text in ("甲乙丙丁戊己庚辛末"):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    rows[#rows + 1] = native_entry(text, 1)
  end
  local owner = dictionary({ab = rows})
  local alias_rows = dictionary({z = {native_entry("末", 0)}})
  local projection = {lookup = function(_, text)
    return text == "末" and "ab!1!-1" or ""
  end}
  local memo = search.readonly_cache(owner, alias_rows, projection)
  for _ = 1, 2 do
    local resolve = search.lexicon("abz", owner, alias_rows, projection, {ab = "\2"},
      function() return -1 end, memo)
    local paths = describe("abz", search.search("abz", resolve), 3)
    check(paths[1].text == "甲末" and paths[1].remaining == "",
      "alias beyond the canonical edge shortlist remains reachable on cold and warm caches")
    check(table.concat(paths[1].codes, ",") == "1,1",
      "shortlist truncation does not change the alias's original native code identity")
  end
end

do
  local empty, alias_rows = dictionary({}), dictionary({})
  local memo = search.readonly_cache(empty, alias_rows, reverse)
  local bounds = {}
  for i = 0, 675 do
    local code = string.char(97 + math.floor(i / 26), 97 + i % 26)
    bounds[code] = "\2"
    search.lexicon(code, empty, alias_rows, reverse, bounds, function() return -1 end, memo)(0)
  end
  check(memo.count <= 512 and memo.rows == 0 and memo.bytes <= 262144,
    "negative lookups cannot create an unbounded session cache")
  local resolve, evicted = search.lexicon("aa", empty, alias_rows, reverse, bounds,
    function() return -1 end, memo)
  resolve(0)
  check(evicted.lookups > 0, "old negative entries are evicted rather than retained forever")
  local dense = {}
  for i = 0, 675 do
    local code, rows = string.char(97 + math.floor(i / 26), 97 + i % 26), {}
    for j = 1, 64 do rows[j] = native_entry("字" .. j, i) end
    dense[code] = rows
  end
  local owner = dictionary(dense)
  memo = search.readonly_cache(owner, alias_rows, reverse)
  for i = 0, 49 do
    local code = string.char(97 + math.floor(i / 26), 97 + i % 26)
    search.lexicon(code, owner, alias_rows, reverse, bounds, function() return -1 end, memo)(0)
  end
  check(memo.rows <= 2048 and memo.count <= 512 and memo.bytes <= 262144,
    "dense homophone buckets remain bounded by total rows, not only lookup count")
  owner = dictionary({aa = {native_entry(string.rep("字", 90000), 1)}})
  memo = search.readonly_cache(owner, alias_rows, reverse)
  search.lexicon("aa", owner, alias_rows, reverse, bounds, function() return -1 end, memo)(0)
  local again, oversized = search.lexicon("aa", owner, alias_rows, reverse, bounds,
    function() return -1 end, memo)
  again(0)
  check(memo.bytes <= 262144 and oversized.lookups > 0, "oversized rows are not retained in the session cache")
end
do
  -- The same alias can initially hit the normalization budget, then acquire a
  -- whole-word ID at a later position. Reusing an edge must not freeze fallback IDs.
  local rows = dictionary({
    ab = { native_entry("你", 1), native_entry("好", 1) },
    zz = { native_entry("你好", 3) },
  })
  local alias_rows = dictionary({ a = {
    native_entry("甲", 0), native_entry("乙", 0), native_entry("丙", 0),
    native_entry("丁", 0), native_entry("你好", 0),
  } })
  local spellings = {
    ["甲"] = "xa xb xc xd xe xf xg xh", ["乙"] = "xi xj xk xl xm xn xo xp",
    ["丙"] = "xq xr xs xt xu xv xw xx", ["丁"] = "ya yb yc yd ye yf yg yh",
    ["你"] = "ab!1!-1", ["好"] = "ab!1!-1", ["你好"] = "zz!3!-1",
  }
  for _, text in ipairs({"甲", "乙", "丙", "丁"}) do
    spellings[text] = spellings[text]:gsub("([a-z]+)", "%1!x")
  end
  local projection = {lookup = function(_, text) return spellings[text] or "" end}
  local memo = search.readonly_cache(rows, alias_rows, projection)
  for _ = 1, 2 do
    local resolve = search.lexicon("abab", rows, alias_rows, projection,
      { ab = "\2" }, function() return -1 end, memo)
    local function alias_at(start)
      for _, item in ipairs(resolve(start)) do
        if item.keys == "a" and item.text == "你好" then return item end
      end
      error("valid alias missing")
    end
    local before, after = alias_at(0), alias_at(2)
    check(before.source == "spelled_alias" and table.concat(before.codes, ",") == "1,1"
      and after.source == "static_alias" and table.concat(after.codes, ",") == "3",
      "cold/warm normalization budgets preserve fallback and whole-word learning IDs")
  end
end
raw = "abqu"
lookup = search.lexicon(raw, native, aliases, reverse, lengths, function() return -1 end)
local spelled = describe(raw, search.search(raw, lookup), #raw)
check(spelled[1].text == "你你去" and table.concat(spelled[1].codes, ",") == "13,13,5",
  "a legitimate alias missing a whole-word native row uses canonical character IDs")
local visits = 0
local malformed = {
  dict_lookup = function() end,
  iter_dict = function() return function()
    visits = visits + 1
    assert(visits <= 64, "rejected native entries must still consume the lookup budget")
    return native_entry("坏", "1,2")
  end end,
}
lookup = search.lexicon("zz", malformed, dictionary({}), reverse, {zz="\2"}, function() return -1 end)
check(#search.search("zz", lookup).paths == 0 and visits == 64, "invalid canonical code vectors cannot cause an unbounded scan")

do
  local rows = dictionary({
    ab = {native_entry("甲", 1)}, abcd = {native_entry("乙", 2)},
    abc = {native_entry("丙丁", 3)}, dd = {native_entry("戊", 4)},
  })
  local static_rows = dictionary({
    abcd = {native_entry("乙", 5)}, d = {native_entry("戊", 6)},
  })
  local projection = {lookup = function(_, text)
    return text == "戊" and "dd!4!-1" or ""
  end}
  local function lexical(text) return text == "乙" and -9000 or -1 end
  local bounds = {ab = "\2\3\4"}
  local provider = search.lexicon("abcdabxx", rows, static_rows, projection,
    bounds, lexical, nil, 9544)
  local function edge_at(position, keys)
    for _, edge in ipairs(provider(position)) do
      if edge.keys == keys then return edge end
    end
    error("missing fixture edge")
  end
  check(edge_at(0, "ab").compatibility == -9544,
    "splitting an actual primary full character carries a compatibility cost")
  check(edge_at(4, "ab").compatibility == 0 and edge_at(0, "ab").compatibility == -9544,
    "repeated lexical edges do not inherit another position's shape evidence")
  provider = search.lexicon("abcd", rows, static_rows, projection, bounds, lexical, nil, 0)
  check(describe("abcd", search.search("abcd", provider), 4)[1].text == "丙丁戊",
    "frequency alone prefers the shorter-code combination in this ambiguity")
  provider = search.lexicon("abcd", rows, static_rows, projection, bounds, lexical, nil, 9544)
  local paths = describe("abcd", search.search("abcd", provider), 4)
  check(paths[1].text == "乙" and paths[1].score == -9000 and paths[1].compatibility == 0,
    "primary full-code evidence can outweigh a frequent shorter-code combination")
  check(paths[2].text == "丙丁戊" and paths[2].compatibility == -9544
    and paths[2].score == paths[2].lexical + paths[2].context + paths[2].compatibility,
    "the alternative remains reachable with independently explainable score components")
  local word_first = dictionary({abcd = {native_entry("丙丁", 7)}})
  provider = search.lexicon("abcd", rows, word_first, projection, bounds, lexical, nil, 9544)
  local short
  for _, edge in ipairs(provider(0)) do if edge.keys == "abc" then short = edge end end
  check(short.compatibility == 0, "a four-key word alias is not evidence of a primary full character")
end

-- Previous and new input use the same glyph relations but (start,finish)
-- moves. Retain neither a stale terminal shape bonus nor altered budgets.
do
  local owner = dictionary({
    ab = {native_entry("甲", 1)}, abcd = {native_entry("甲", 2)},
    aa = {native_entry("乙", 3)}, abaa = {native_entry("甲乙", 4)},
  })
  local al = dictionary({abcd={native_entry("甲", 2)}})
  local reverse_empty = {lookup=function() return "" end}
  local bounds = {ab="\2\4",aa="\2"}
  local index = function(s) return s=="ab" or s=="aa" or s=="abaa" end
  local memo = search.readonly_cache(owner, al, reverse_empty)
  local function digest(raw, use_cache)
    local provide, stats = search.lexicon(raw, owner, al, reverse_empty, bounds,
      function() return -1 end, memo, 9000, true, index, use_cache)
    local result = {}
    for _, node in ipairs(search.search(raw, provide, nil, true).paths) do
      local p = search.describe(raw, node)
      result[#result+1] = table.concat({p.text, p.preedit, p.score, p.finish}, "|")
    end
    return table.concat(result, "\n"), stats
  end
  for _, raw in ipairs({"abcdabcd", "abcdaa", "abcda", "abdaa", "abcdaa", "abcdabcd"}) do
    check(digest(raw, false)==digest(raw, true), "incremental reuse cannot alter output")
  end
  local _, warm = digest("abcdaa", true)
  check(warm.reused_glyph_groups and warm.reused_glyph_groups > 0, "warm query must actually reuse groups")
  local plan_hits, edge_hits = 0, 0
  local function shared_score(t) return -#t end
  local function frontier_digest(raw, cached)
    local provide, stats = search.lexicon(raw, owner, al, reverse_empty, bounds,
      shared_score, cached and memo or nil, 9000, true, index, false, cached)
    local result = search.search(raw, provide, nil, true)
    local all = {}
    for _, node in ipairs(result.paths) do
      local p = search.describe(raw, node)
      all[#all+1] = table.concat({p.text, p.preedit, p.score, p.finish, p.tie, p.remaining,
        p.canonical_key or '',table.concat(p.sources, ',')}, "|")
    end
    plan_hits = plan_hits + (stats.mixed_plan_hits or 0)
    edge_hits = edge_hits + (stats.reused_edges or 0)
    return table.concat(all, "\n"), stats.truncated, stats.normalization_budget, result.truncated_edges
  end
  local function same(raw)
    local a, b, c, d = frontier_digest(raw, false)
    local x, y, z, w = frontier_digest(raw, true)
    check(a==x and b==y and c==z and d==w, "append/edit must preserve paths, budgets and tie order")
  end
  local sequence = "abcdaaabcdaaabcdaaabcdaaaaaaaa"
  for pos=5,#sequence do same(sequence:sub(1,pos)) end
  for pos=#sequence-1,5,-1 do same(sequence:sub(1,pos)) end
  for pos=5,#sequence do
    same(sequence:sub(1,pos) .. 'z' .. sequence:sub(pos+1))
    same(sequence)
  end
  same("aaaaa")
  same(sequence)
  same(sequence .. "abcd")
  check(plan_hits > 0, "test must exercise actual mixed frontier reuse")
  check(edge_hits > 20, "test must reuse lexical edges across edits")
  -- Rime 1.10's bundled 2023 Lua exposes decode on Memory, not Memory.dict.
  local native_dict = owner.dict
  owner.dict = nil
  function owner:decode(c) return native_dict:decode(c) end
  local l1, l2, l3, l4 = frontier_digest(sequence, true)
  owner.dict, owner.decode = native_dict, nil
  local n1, n2, n3, n4 = frontier_digest(sequence, true)
  check(l1==n1 and l2==n2 and l3==n3 and l4==n4,
    "old direct Memory.decode has the same exact candidates and quotas")
  local provide = search.lexicon("abcdabcd", owner, al, reverse_empty, bounds, function() return -1 end,
    nil, 9000, true, index)
  local function is_terminal(at)
    for _, e in ipairs(provide(at)) do
      if e.keys=="abcd" and e.text=="甲" then return e.final_shape end
    end
    error("missing exact four-key glyph")
  end
  check(not is_terminal(0) and is_terminal(4), "terminal bonus is position-specific in prepared edge cache")
end

local stale_model = {identity="old", policy="joint-frequency-context-shape-v3",
  primary_full_code_split_penalty=9544, total_reward=0, characters_packed="", transitions_packed=""}
check(not pcall(search.scorer, stale_model, "new"), "a cached model from another deployment cannot score candidates")
check(not pcall(search.scorer, stale_model), "missing schema/model binding fails closed")

-- The open composer must prove both character readings. A false native
-- sentence does not establish either spelling.
local empty = { lookup = function() return "" end }
check(search.attested_two_character("nihc", "你好", empty, native), "two attested phonetic glyphs")
check(not search.attested_two_character("nihc", "好你", empty, native), "reversed glyphs rejected")
check(not search.attested_two_character("nix", "你好", empty, native), "incomplete phonetic tail rejected")

-- Compare retained beams, complete backpointers and traversal ties against
-- a new search after edits. Generate fresh edges so identity is insufficient.
do
  local frontier, reused = {}, 0
  local row = function(previous)
    if previous and previous.text == "甲" then return { ["乙"] = 15 } end
    return false
  end
  local function generate(raw, change)
    local visits = {}
    return function(start)
      visits[#visits+1] = start
      local edges = {}
      for n=1, math.min(4, #raw-start) do
        local keys = raw:sub(start+1, start+n)
        for j=1, n do
          local glyph = ({"甲","乙","丙","丁"})[j]
          edges[#edges+1] = {
            keys=keys, text=glyph, lexical=-n*2 + (j % 2), word=n>1,
            codes={n,j}, source="fixture", native_key=keys..j,
            shape_evidence=n-1, glyph_exact4=n==4,
            final_shape=n==4 and start+n==#raw or nil,
            compatibility=change==start and -50 or 0,
          }
        end
      end
      return edges
    end, visits
  end
  local function same_path(a, b)
    while a and b do
      for _, name in ipairs({"score","lexical","context","finish","count","serial","shaped",
                             "compatibility","word","fully_shaped","surface"}) do
        if a[name] ~= b[name] then return false end
      end
      if a.edge and (not b.edge or a.edge.native_key~=b.edge.native_key
          or a.edge.text~=b.edge.text or a.edge.keys~=b.edge.keys
          or table.concat(a.edge.codes,",")~=table.concat(b.edge.codes,",")) then
        return false
      end
      a,b=a.previous,b.previous
    end
    return not a and not b
  end
  local function compare(raw, change)
    local left, visits = generate(raw, change)
    local right, fresh_visits = generate(raw, change)
    local cached = search.search(raw, left, nil, true, row, frontier)
    local fresh = search.search(raw, right, nil, true, row)
    check(table.concat(visits,",")==table.concat(fresh_visits,","), "provider order and budgets")
    check(#cached.paths==#fresh.paths and cached.truncated_edges==fresh.truncated_edges,
          "pending paths and limits match a cold search")
    for i=1,#cached.paths do
      check(same_path(cached.paths[i],fresh.paths[i]), "all path ancestry, ties and scores survive an edit")
    end
    reused = reused + cached.reused
  end
  local raw = ""
  for i=1,35 do raw = raw..("abcd"):sub(i%4+1,i%4+1); compare(raw) end
  local seed = 7
  for i=1,80 do
    seed = (seed * 16807) % 2147483647
    local index = (seed % #raw)+1
    local replacement = ({"", "a", "x", "pq"})[i%4+1]
    raw = raw:sub(1,index-1) .. replacement .. raw:sub(index+1)
    compare(raw, i%3==0 and (index%7) or nil)
  end
  while #raw>1 do raw=raw:sub(1,-2); compare(raw) end
  check(reused>200, "prefix reuse exercised")
end

print(string.format("PASS joint key/text search: %d assertions (pure Lua, not librime)", checks))
