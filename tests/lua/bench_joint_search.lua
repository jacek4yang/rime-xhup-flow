-- Run from the repository root:
--   lua tests/lua/bench_joint_search.lua /path/to/baseline/joint_decoder.lua
-- This uses synthetic, prebuilt edges and Lua process CPU time. It excludes
-- native lookup, candidate construction and frontend latency. No speed gate.
assert(arg and #arg == 1, "expected the path to the baseline Lua module")
local base = dofile(arg[1])
local tuned = dofile("rime/lua/xhup_flow/joint_decoder.lua")
local state = 103
local function sample(limit)
  state = state * 16807 % 2147483647
  return state % limit
end
local function fixture(length, keys, rows, bad)
  local raw = {}
  for i = 1,length do raw[i] = string.char(97+sample(keys)) end
  raw = table.concat(raw)
  local by_start = {}
  for i=0,length-1 do
    local edges={}
    for span=1,math.min(length-i,12) do
      local code=raw:sub(i+1,i+span)
      for rank=1,rows do
        local s=sample(99)
        local lexical=sample(14)-9
        if bad and s==0 then lexical=math.huge elseif bad and s==1 then lexical=0/0 end
        edges[#edges+1] = {keys=code,text="edge"..rank,lexical=lexical,
          compatibility=sample(8)-6,mode=sample(9),codes={span,rank},
          native_key=code .. " ",source="synthetic"}
      end
    end
    if bad then
      for j = 1, sample(320) do edges[#edges+1]={keys="!",lexical=1} end
    end
    by_start[i]=edges
  end
  return raw, function(start) return by_start[start] end
end
local function score(p,e)
  return p and ((p.mode - e.mode) % 7 - 3) or 0
end
local function sig(m,raw,provider)
  local r=m.search(raw,provider,score)
  local out = {tostring(r.truncated_edges),tostring(r.reason)}
  for _,o in ipairs(r.paths) do
    local p = m.describe(raw,o,7)
    out[#out+1]=table.concat({p.start,p.finish,p.text,p.preedit,p.canonical_key,p.remaining,
      p.lexical,p.context,p.compatibility,p.score,p.tie,o.count,table.concat(p.codes,",")},":")
  end
  return table.concat(out,"\n")
end
for case = 1, 500 do
  local raw, p = fixture(1+sample(128),1+sample(10),1+sample(12), true)
  assert(sig(base, raw, p) == sig(tuned, raw, p), "behavior drift in case " .. case)
end
print("500 deterministic whole-path comparisons PASS")
for _,length in ipairs({6,16,32,64,96}) do
  local raw,p = fixture(length,6,5)
  local function timed(m)
    collectgarbage()
    local start=os.clock()
    local sum=0
    for _=1,200 do sum=sum+#m.search(raw,p,score).paths end
    assert(sum>0)
    return (os.clock()-start)*1000/200
  end
  local A, B = {}, {}
  for i = 1, 7 do
    if i % 2 == 1 then A[i] = timed(base); B[i] = timed(tuned)
    else B[i] = timed(tuned); A[i] = timed(base) end
  end
  local ratios = {}
  for i = 1, 7 do ratios[i] = B[i] / A[i] end
  table.sort(A);table.sort(B);table.sort(ratios)
  print(string.format("%3d keys: base %.3f ms; tuned %.3f ms; median paired ratio %.3f",length,A[4],B[4],ratios[4]))
end
