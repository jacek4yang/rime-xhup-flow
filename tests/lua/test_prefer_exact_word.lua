dofile("tests/lua/runtime_path.lua")
local module = require("xhup_flow.prefer_exact_word")
local function row(text, finish, kind, start)
  return { text = text, start = start or 0, _end = finish or 4, type = kind or "table" }
end
local function run(code, rows)
  local seen, at = {}, 0
  yield = function(candidate) seen[#seen + 1] = candidate end
  module.func({iter=function()
    return function() at = at + 1; return rows[at] end
  end}, {engine={context={input=code}}})
  return seen
end
local fish, word, reduction, tail = row("鲑"), row("规约"), row("归约"), row("鲑",2)
local function same(actual, expected)
  assert(#actual == #expected)
  for i, candidate in ipairs(expected) do assert(actual[i] == candidate, i) end
end
same(run("gvyt", {fish, word, reduction, tail}), {word, fish, reduction, tail})
local learned = row("规约", 4, "user_table")
same(run("gvyt", {fish, learned, reduction, tail}), {learned, fish, reduction, tail})
same(run("gvy", {fish, word, reduction}), {fish, word, reduction})
same(run("gvytde", {fish, word, reduction}), {fish, word, reduction})
local other, partial, predicted, shifted = row("其他"), row("规约", 2),
  row("规约", 4, "completion"), row("规约", 4, "table", 2)
same(run("gvyt", {other, word, fish}), {other, word, fish})
same(run("gvyt", {fish, partial, predicted, shifted, other, word}),
  {fish, partial, predicted, shifted, other, word})
same(run("gvyt", {fish, reduction, tail}), {fish, reduction, tail})
print("PASS exact word exception preserves every original object and guards incomplete spans")
