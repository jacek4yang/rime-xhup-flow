dofile("tests/lua/runtime_path.lua")
local index = require("xhup_flow.prefix_index")
local hash = string.rep("a", 64)
local sample = {policy="xhup-exact-sound-prefix-v3", identity=hash,
  widths={[2]={aa=""}, [4]={aa="aabbzz"}}, slots={aa=1}, pages={}}
local loads = 0
for i=1,48 do sample.pages[i]=function()
  loads=loads+1
  return i==1 and {[6]={aa="bbccbbdd"}} or {}
end end
sample.slots.aa = 49
assert(index.open(sample,hash)==nil, "out-of-range page must fail")
sample.slots.aa = 1
local contains = assert(index.open(sample,hash))
for _, code in ipairs({"aa","aaaa","aabb","aazz","aabbcc","aabbdd"}) do
  assert(contains(code), "missed exact prefix " .. code)
end
for _, code in ipairs({"a","bb","aab","aacc","aabbcd","bbbb","aaaaaa"}) do
  assert(not contains(code), "accepted an absent prefix " .. code)
end
assert(index.open(sample,string.rep("b",64))==nil, "stale index must fail")
assert(index.open(nil,hash)==nil, "missing index must fail")
local root = assert(arg[1])
package.path = root .. "/lua/?.lua;" .. package.path
assert(loads == 1, "reuse the same immutable page")
sample.pages[1] = function() return nil end
local damaged = assert(index.open(sample,hash))
assert(not pcall(damaged,"aabbcc"), "a damaged page stops decoding")
local generated = assert(loadfile(root.."/lua/xhup_flow/data/mixed_prefixes.lua"))()
local has = assert(index.open(generated,generated.identity))
local count = 0
local flow = assert(io.open(root.."/xhup_flow_flow.dict.yaml"))
for line in flow:lines() do
  if line == "..." then break end
end
for line in flow:lines() do
  local text, code = line:match("^([^\t]+)\t([a-z]+)\t")
  if text then
    local n = 0
    for _ in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n+1 end
    if n > 1 then
      for k=2,#code,2 do assert(has(code:sub(1,k)), "lexicon prefix is missing: " .. code) end
      count = count+1
    end
  end
end
flow:close()
assert(count>1000000,"no real dictionary")
print("PASS prefix index exact positives for " .. count .. " generated word rows")
