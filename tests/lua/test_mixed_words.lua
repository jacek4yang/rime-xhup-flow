dofile("tests/lua/runtime_path.lua")
local lattice = require("xhup_flow.mixed_words")
local joint = require("xhup_flow.joint_decoder")

local function token(finish, sound, glyph, span)
  return { finish = finish, sound = sound, glyphs = {[glyph] = true}, span = span,
    shape = math.max(0, span - 2), one = span == 1 and 1 or 0 }
end
local function match(keys, edges, dict, prefixes)
  local budget = { left = 24 }
  local proposals = lattice.collect(keys, 0, function(start)
    return edges[start] or {}
  end, function(sound, limit)
    limit.left = limit.left - 1
    return dict[sound] or {}
  end, function(sound, limit)
    limit.left = limit.left - 1
    return prefixes[sound]
  end, budget)
  assert(budget.left <= 24)
  return proposals
end
local dictionary = { uuru = { { text = "输入" }, { text = "输如" } } }
local variants = {
  {"uuiru", token(5, "ru", "入", 2)}, {"uuirup", token(6, "ru", "入", 3)},
  {"uuirupn", token(7, "ru", "入", 4)},
}
for _, r in ipairs(variants) do
  local found = match(r[1], {[0]={token(3, "uu", "输", 3)},[3]={r[2]}}, dictionary, {})
  assert(#found == 1 and found[1].item.text == "输入", "shapes must constrain glyphs even under the same sound")
end
local overlap = match("abcde", {
  [0]={token(2,"aa","甲",2),token(3,"ab","乙",3)},
  [2]={token(5,"cc","丙",3)}, [3]={token(5,"dd","丁",2)},
}, { aacc={{text="甲丙"}},abdd={{text="乙丁"}} }, {})
assert(#overlap == 2, "different compatible cuts must survive")
local composed = joint.search("abc", function(i)
  if i == 0 then return {{ keys="a", text="甲", lexical=9 }, { keys="ab", text="乙丙", lexical=3, word=true }} end
  if i == 1 then return {{ keys="bc", text="丁", lexical=9 }} end
  return {{ keys="c", text="戊", lexical=1 }}
end, nil, true)
local full = {}
for _, node in ipairs(composed.paths) do
  if node.finish == 3 then full[#full+1] = joint.describe("abc", node).text end
end
assert(#full == 1 and full[1] == "乙丙戊", "unattested all-single splices must not be emitted over a known lexical path")
local single = joint.search("aaaa",function(i)
  return i==0 and {{keys="aaaa",text="甲",lexical=1,glyph_exact4=true}} or {}
end,nil,true)
assert(joint.describe("aaaa",single.paths[1]).text=="甲", "standalone exact characters remain available")
print("PASS mixed word lattice: compatible glyphs, three shape lengths, competing cuts, lexical-only composition")
