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
local function fits(word, prev)
  local chars = word.glyphs or M.characters(word.text)
  if #chars ~= prev.depth then return false end
  for i = #chars, 1, -1 do
    if not prev.glyphs[chars[i]] then return false end
    prev = prev.previous
  end
  return true
end

local function prefer(a, b)
  local ea, eb = a.shape - a.one, b.shape - b.one
  if ea ~= eb then return ea > eb end
  if a.finish ~= b.finish then return a.finish > b.finish end
  if a.sound ~= b.sound then return a.sound < b.sound end
  return a.cuts < b.cuts
end

-- Retain only dictionary-validated traversal structure. Native word rows,
-- stop-on-budget decisions, terminal shape affinity and scores are always
-- reconstructed by the query using its own state.
local function layer(frontier, depth, tokens_at, indexed_prefix)
  local nexts, unique, touched, token_offsets = {}, {}, {}, {}
  local right = 0
  local step = 8 ^ (depth - 1)
  for _, p in ipairs(frontier) do
    if not touched[p.finish] then
      touched[p.finish] = true
      token_offsets[#token_offsets + 1] = p.finish
      right = math.max(right, p.finish + 4)
    end
    for _, t in ipairs(tokens_at(p.finish)) do
      local sound = p.sound .. t.sound
      -- Reject impossible prefixes before allocating a state or identity.
      if not indexed_prefix or indexed_prefix(sound) then
        -- Equal sound + cut history uniquely determines the old identity.
        -- With sound and finish tied, the old string compared the last span
        -- first, then earlier spans; fixed-width reversed digits do the same.
        local cuts = p.cuts + t.span * step
        local by_sound = unique[cuts]
        if not by_sound then by_sound = {}; unique[cuts] = by_sound end
        if not by_sound[sound] then
          by_sound[sound] = true
          nexts[#nexts + 1] = { finish = t.finish, depth = depth, sound = sound,
            glyphs = t.glyphs, previous = p, shape = p.shape + t.shape,
            one = p.one + t.one, cuts = cuts }
        end
      end
    end
  end
  table.sort(nexts, prefer)
  local truncated = #nexts > M.max_states
  for i = #nexts, M.max_states + 1, -1 do nexts[i] = nil end
  -- A state exactly at the old end was not expanded. Treat the following
  -- key as a dependency even if no old token window reached that key.
  for _, state in ipairs(nexts) do right = math.max(right, state.finish + 1) end
  return { states = nexts, token_offsets = token_offsets, right = right, truncated = truncated }
end

-- previous[depth] may be reused only across a shared raw prefix that covers
-- every token window consulted up to this depth. A window has four possible
-- keys even when the composition currently stops earlier. Thus appending
-- can never make a previously clipped window silently reusable.
function M.collect(raw, start, tokens_at, lookup, could_extend, budget, trace, indexed_prefix, plan, common)
  local frontier, out = { { finish = start, depth = 0, sound = "", shape = 0, one = 0, cuts = 0 } }, {}
  local may_reuse = plan ~= nil and indexed_prefix ~= nil
  for depth = 1, M.max_chars do
    local saved = may_reuse and plan[depth] or nil
    if saved and saved.right <= common then
      -- Re-establish the same query-local canonical lookups, in the original
      -- order, before spending the word-probe quota. Return values are pure.
      for _, offset in ipairs(saved.token_offsets) do tokens_at(offset) end
      if trace then trace.mixed_plan_hits = (trace.mixed_plan_hits or 0) + 1 end
    else
      if may_reuse then
        -- Deeper layers depended on this frontier, including tie breaks.
        for later = depth, M.max_chars do plan[later] = nil end
      end
      saved = layer(frontier, depth, tokens_at, indexed_prefix)
      if may_reuse then
        plan[depth] = saved
        if depth > 1 then saved.right = math.max(saved.right, plan[depth - 1].right) end
      end
    end
    local nexts = saved.states
    frontier = {}
    for i = 1, #nexts do
      local state = nexts[i]
      if depth >= 2 and (state.shape > 0 or state.one > 0) then
        local code = raw:sub(start + 1, state.finish)
        local seen
        for _, w in ipairs(lookup(state.sound, budget)) do
          local matched
          if not seen or not seen[w.text] then
            local matches = may_reuse and state.matches
            if matches then matched = matches[w.text] end
            if matched == nil then
              matched = fits(w, state)
              if may_reuse then
                if not matches then
                  matches = {}; state.matches = matches
                  state.match_count = 0
                end
                -- Never retain arbitrary custom lookup output.
                if state.match_count < 24 then
                  matches[w.text] = matched
                  state.match_count = state.match_count + 1
                end
              end
            end
          end
          if matched then
            if not seen then seen = {} end
            seen[w.text] = true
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
    if trace and saved.truncated then trace.truncated = trace.truncated + 1 end
    if #frontier == 0 or budget.left <= 0 then break end
  end
  return out
end
return M
