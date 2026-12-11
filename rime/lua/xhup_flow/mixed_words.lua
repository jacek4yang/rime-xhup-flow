-- Bounded intersection of the exact character-code lattice and the native
-- word dictionary. A sound string is only a lookup key: every returned word
-- must also match a character permitted at each of the original key spans.
local M = { max_chars = 8, max_states = 18, max_probes = 40, max_edges = 24 }
local utf8char = "[%z\1-\127\194-\244][\128-\191]*"
function M.characters(text)
  local chars = {}
  for c in text:gmatch(utf8char) do chars[#chars + 1] = c end
  return chars
end
local function fits(text, prev)
  local chars = M.characters(text)
  if #chars ~= prev.depth then return false end
  for i = #chars, 1, -1 do
    if not prev.glyphs[chars[i]] then return false end
    prev = prev.previous
  end
  return true
end

function M.collect(raw, start, tokens_at, lookup, could_extend, budget, trace, indexed_prefix)
  local frontier, out, seen = { { finish = start, depth = 0, sound = "", shape = 0, one = 0 } }, {}, {}
  for depth = 1, M.max_chars do
    local nexts, unique = {}, {}
    for _, p in ipairs(frontier) do
      for _, t in ipairs(tokens_at(p.finish)) do
        local item = { finish = t.finish, depth = depth, sound = p.sound .. t.sound,
          glyphs = t.glyphs, previous = p, shape = p.shape + t.shape, one = p.one + t.one }
        -- Different glyph restrictions or previous cuts are not equivalent.
        local key = item.sound .. ":" .. item.finish .. ":" .. t.span .. ":" .. (p.identity or "")
        -- For indexed search, discard impossible sound prefixes *before*
        -- taking the bounded shortlist. Never use frequency to delete a
        -- dictionary prefix; exact glyph checks still follow at word ends.
        if not unique[key] and (not indexed_prefix or indexed_prefix(item.sound)) then
          item.identity, unique[key] = key, true
          nexts[#nexts + 1] = item
        end
      end
    end
    -- More typed evidence first. Bound total work rather than enumerating all
    -- partitions. Raw offset/depth tie-breakers keep replay deterministic.
    table.sort(nexts, function(a, b)
      local ea, eb = a.shape - a.one, b.shape - b.one
      if ea ~= eb then return ea > eb end
      if a.finish ~= b.finish then return a.finish > b.finish end
      return a.identity < b.identity
    end)
    frontier = {}
    for i = 1, math.min(#nexts, M.max_states) do
      local state = nexts[i]
      if depth >= 2 and (state.shape > 0 or state.one > 0) then
        local code = raw:sub(start + 1, state.finish)
        for _, w in ipairs(lookup(state.sound, budget)) do
          local key = state.identity .. "\0" .. w.text
          if not seen[key] and fits(w.text, state) then
            seen[key] = true
            out[#out + 1] = { code = code, item = w, shape = state.shape, one = state.one, path = state }
            if #out == M.max_edges then return out end
          end
        end
      end
      if state.finish < #raw and (depth == 1 or (state.shape == 0 and state.one == 0)
          or indexed_prefix or could_extend(state.sound, budget)) then
        frontier[#frontier + 1] = state
      end
    end
    if trace and #nexts > M.max_states then trace.truncated = trace.truncated + 1 end
    if #frontier == 0 or budget.left <= 0 then break end
  end
  return out
end
return M
