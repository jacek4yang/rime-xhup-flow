dofile("tests/lua/runtime_path.lua")
local policy = require("xhup_flow.native_tail")
local package_root = assert(arg[1], "pass the independently verified generated package")
local index = dofile(package_root .. "/lua/xhup_flow/data/native_edges.lua")
package.loaded["xhup_flow.data.native_edges"] = index
local checks = 0
local function check(ok, why) assert(ok, why); checks = checks + 1 end

-- Independently consume the actual native dictionary format, not the generator's
-- internal rows. Every spelling the old planner could query must remain possible.
for _, name in ipairs({"xhup_flow_flow.dict.yaml", "xhup_flow_user.dict.yaml"}) do
  local file = assert(io.open(package_root .. "/" .. name, "r"))
  local body = false
  for line in file:lines() do
    if body then
      local code = assert(line:match("^[^\t]+\t([a-z]+)\t"), "invalid native dictionary row")
      if #code >= 2 and #code <= policy.MAX_EDGE then
        local lengths = index[code:sub(1, 2)]
        check(lengths and lengths:find(string.char(#code), 1, true),
          "compiled projection cannot remove a native spelling")
      end
    elseif line == "..." then body = true end
  end
  file:close()
end

Segment = function(start, finish) return { start = start, _end = finish } end
local function fixture(lengths, exact)
  local queries, lookups, current = {}, 0, ""
  local env = { engine = { context = {set_property=function() end} },
    edge_lengths=lengths, lexical_score=function() end, lexical_cache={}, joint_ready=true, serial=0,
    joint={
      lexicon=function() return {}, {lookups=0, normalization_budget=0, truncated=0} end,
      search=function() return {paths={}, truncated_edges=0} end
    },
    policy={rank=function(input, part, owner, _, alternatives)
      alternatives(input, part, owner, 0, 3)
      return function() end
    end}
  }
  local native = { query = function(_, query)
    queries[#queries + 1] = query
    return nil -- observe boundary requests; native candidate semantics have their own suite
  end }
  env.native = native
  env.memory = {
    dict_lookup = function(_, code) current = code; lookups = lookups + 1 end,
    iter_dict = function()
      local done = false
      return function()
        if not done and exact[current] then done = true; return { text = "edge" } end
      end
    end,
  }
  yield = function() error("this fixture has no native candidates") end
  return env, function(input, start)
    queries, lookups = {input}, 0
    policy.func(input, { start = start, _end = start + #input, tags = {}, has_tag=function() return true end }, env)
    return table.concat(queries, "|"), lookups
  end
end

local exact = { ni = true, hc = true, hcnz = true, nihc = true, qu = true, jbz = true }
local _, indexed = fixture(index, exact)
-- Only the oracle admits all lengths. The production index is mandatory.
local bytes = {}
for size = 2,policy.MAX_EDGE do bytes[#bytes+1] = string.char(size) end
local full = table.concat(bytes)
local all_lengths = setmetatable({}, {__index=function() return full end})
local _, exhaustive = fixture(all_lengths, exact)
-- Reuse each session across appends, backspaces and edits; the immutable index
-- must never retain per-input negative results or alter deterministic boundaries.
for _, input in ipairs({"jbzqu", "nihcnzqu", "nihcnznihcnzqu", string.rep("nihcnzqu", 16)}) do
  for length = 1, #input do
    local raw = input:sub(1, length)
    local expected = exhaustive(raw, 7)
    local actual = indexed(raw, 7)
    check(actual == expected, "every growing prefix retains exhaustive boundary queries")
  end
  for length = #input, 1, -1 do
    check(indexed(input:sub(1, length), 0) == exhaustive(input:sub(1, length), 0),
      "backspace and cursor-origin changes retain boundaries")
  end
end
local _, new_index = fixture(index, exact)
local _, new_reference = fixture(all_lengths, exact)
local queries, reduced = new_index(string.rep("nihcnzqu", 16), 0)
local expected, original = new_reference(string.rep("nihcnzqu", 16), 0)
local repeated, warm = new_index(string.rep("nihcnzqu", 16), 0)
check(repeated == queries and warm == 0, "unchanged spans use only immutable dictionary evidence")
check(queries == expected and reduced < original, "same plans with fewer native lookups")
check(indexed("nihcnzqu", 0):find("|ni hcnz qu", 1, true), "variable-length full path survives")
check(indexed("jbzqu", 0):find("|jbz qu", 1, true), "three-plus-two path survives")

-- Never accept a custom namespace, pack, prism or stale index.
for _, setting in ipairs({"dictionary", "prism", "packs", "old_api", "missing", "stale"}) do
  local properties = {}
  local config = {
    get_bool=function() return false end,
    get_list=function() if setting=="packs" then return {} end end,
    get_string=function(_, key)
      if key=="flow_lookup/dictionary" then return setting=="dictionary" and "custom" or "xhup_flow_user" end
      if key=="flow_lookup/prism" and setting=="prism" then return "custom" end
      if key=="flow_lookup/compiled_index_id" and setting~="missing" then
        return setting=="stale" and "stale" or index.identity
      end
    end
  }
  if setting=="old_api" then config.get_list=nil end
  Component={Translator=function() return {} end}
  Memory=function() return {} end
  local env = { engine = { schema={config=config}, context={
    set_property=function(_, k,v) properties[k]=v end
  } } }
  policy.init(env)
  check(not env.joint_ready and not env.edge_lengths and properties.xhup_flow_joint_decoder_status=="fault",
        "invalid index must stop initialization: "..setting)
  policy.fini(env)
end
print("PASS native edge index: " .. checks .. " assertions, lookups " .. original .. " -> " .. reduced)
