-- Supplemental diagnostics on a disposable copy only. Record whether a
-- public target can be spelled by the edges actually offered to search.
-- The production replay independently supplies every measured outcome.
local translator = require("xhup_flow.native_tail_distribution")
local decoder = require("xhup_flow.joint_decoder")
local search, translate = decoder.search, translator.func
local context

function translator.func(input, segment, env)
  context = env.engine.context
  return translate(input, segment, env)
end

function decoder.search(raw, provider, ...)
  local target = context:get_property("xhup_diagnostic_target")
  local reachable = { [0] = { [0] = true } }
  local function observe(start)
    local edges = provider(start)
    local offsets = reachable[start]
    if offsets then
      for _, edge in ipairs(edges) do
        for offset in pairs(offsets) do
          local last = offset + #edge.text
          if target:sub(offset+1, last) == edge.text then
            local finish = start + #edge.keys
            reachable[finish] = reachable[finish] or {}
            reachable[finish][last] = true
          end
        end
      end
    end
    return edges
  end
  local result = search(raw, observe, ...)
  local stage = "edge_gap"
  if reachable[#raw] and reachable[#raw][#target] then
    stage = "pruning"
    for _, node in ipairs(result.paths) do
      if node.finish == #raw then
        local text = ""
        while node.edge do
          text, node = node.edge.text .. text, node.previous
        end
        if text == target then stage = "menu_policy"; break end
      end
    end
  end
  context:set_property("xhup_diagnostic_stage", stage)
  return result
end
return translator
