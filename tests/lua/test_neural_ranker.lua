dofile("tests/lua/runtime_path.lua")
local ranker = require("xhup_flow.neural_ranker")
local calls = {}
local reverse = {lookup = function(_, key)
  calls[key] = (calls[key] or 0) + 1
  return key == "cd" and "cd!42!-14.0 cd!43!-9" or ""
end}
local function row(text, score)
  return {text=text, score=score, user=0, node={shaped=0, compatibility=0}}
end
local function test(rows, index, keys)
  local old = {}
  for i, r in ipairs(rows) do old[i] = r end
  ranker.reorder(rows, keys or 6, reverse)
  assert(#old == #rows)
  if index then old[1], old[index] = old[index], old[1] end
  for i, r in ipairs(rows) do assert(old[i] == r, "unexpected change at " .. i) end
end

-- No lookup until every eligible row has been validated.
test({})
test({row("a", 1)})
for keys = 1, 3 do
  test({row("ab", 1), row("cd", 0)}, nil, keys)
  test({row("ab", 1), row("x", 0)}, nil, keys)
end
test({row("ab", 1), row("cd", 1)})
test({row("ab", 1), row("ab", 0)})
for _, key in ipairs({"protected", "learned", "user", "node", "score", "complete", "text"}) do
  local a = {row("ab", 1), row("cd", 0), row("ef", -1)}
  local r = a[key == "protected" and 1 or 3]
  if key == "protected" or key == "learned" then r[key] = true
  elseif key == "score" or key == "complete" then r[key] = math.huge
  else r[key] = nil end
  test(a)
end
for _, key in ipairs({"compatibility", "shaped"}) do
  local a = {row("ab", 1), row("cd", 0)}
  a[2].node[key] = 0/0
  test(a)
  a[2].node[key] = nil
  test(a)
end
local a = {row("ab", 1), row("cd", 0)}
a[2].user = 5
test(a)
assert(next(calls) == nil)

-- Two units of pair evidence give 970, against an 821 leader prior.
-- At 149 the scores tie. One point less must move the genuine object.
test({row("ab", 149), row("cd", 0)})
test({row("ab", 148), row("cd", 0)}, 2)
assert(calls.cd == 2)
calls = {}
test({row("abcd", 1), row("bcde", 0)})
assert(calls.bc == 1 and calls.bcd == 1 and calls.e == 1)
test({row("abcd", 1), row("bcde", 0)})
assert(calls.bc == 2 and calls.bcd == 2)
-- The shorter candidate needs the positive part of the hinge to win.
-- For six keys the difference in activation is 7263.
test({row("ab", 20000), row("x", 0)}, 2)
test({row("ab", 20000), row("x", 0)}, nil, 2)
test({row("ab", 1), row("x", 0)}, 2, 4)
local han = string.char(228, 184, 173)
test({row(han .. han, 1), row(han, 0)}, 2)
test({row("ab", 10), row("ef", 9), row("gh", 8), row("ij", 7),
      row("kl", 6), row("x", 5)})
-- The optional translator cache reuses only immutable lexical features.
local shared = {}
calls = {}
local function cached(owner, dictionary, gap)
  local rows = {row("ab", gap), row("cd", 0)}
  ranker.reorder(rows, 6, dictionary, owner)
  return rows[1].text
end
assert(cached(shared, reverse, 148) == "cd")
assert(cached(shared, reverse, 149) == "ab" and calls.cd == 1)
assert(cached({}, reverse, 148) == "cd" and calls.cd == 2)
assert(cached(shared, {lookup=function() return "" end}, 148) == "ab")
for i = 1, 300 do
  ranker.reorder({row(tostring(i), 10), row("xy", 0)}, 6, reverse, shared)
  assert(shared.neural.size <= 128)
end
assert(cached(shared, reverse, 148) == "cd")
-- Check the actual policy hook with native objects. A remainder after a
-- prefix selection and a clipped leading segment must retain native order.
local policy = require("xhup_flow.joint_policy")
local function first(start, clipped, enabled)
  local function native(text)
    return {text=text, start=start, _end=start+6, type="table"}
  end
  local function node(text, value)
    return {surface=text, finish=6, score=value, shaped=0, compatibility=0, count=2}
  end
  local a, b = native("ab"), native("cd")
  local env = {
    engine={context={get_option=function(_, k) return enabled and k=="neural_ranker" end}},
    native={query=function() return nil end}, query_count=0, fixed_first={},
    aliases={dict_lookup=function() end, iter_dict=function() return function() end end},
    reverse=reverse, lexical_cache={},
  }
  local fetch = policy.rank("abcdef", {start=start, _end=start+6}, env,
    {node("ab",148),node("cd",0)}, function() return {a,b} end, false, clipped)
  return fetch() == b
end
assert(first(0, false, true))
assert(not first(0, false, false))
assert(not first(2, false, true))
assert(not first(0, true, true))
print("PASS optional neural ranker, guards, cache, ties and hinge")
