-- One menu for every Chinese segment. A record carries both its evidence and
-- its genuine native representation. Quality values from different translators
-- are deliberately not comparable. No provider gets to emit its own stream.
local M = {}
local function count(text)
  return utf8 and utf8.len(text) or #require("xhup_flow.mixed_words").characters(text)
end

local function before(a, b)
  if a.finish ~= b.finish then return a.finish > b.finish end
  if a.protected ~= b.protected then return a.protected end
  if a.score ~= b.score then return a.score > b.score end
  return a.serial < b.serial
end

-- Score a complete lexical proposal by re-reading its actual key boundaries.
-- Spaces in a native preedit are display separators, never input positions.
-- A failed reconstruction can still supply the genuine object for a path
-- independently proved in the lattice.
local function lexical_score(input, candidate, env, readings)
  local preedit = candidate.preedit
  if not preedit or preedit:gsub(" ", "") ~= input then return nil end
  local position, offset, value, previous = 1, 0, 0, nil
  local text = candidate.text
  for token in preedit:gmatch("[a-z]+") do
    -- A native homophone bucket can supply hundreds of proposals. Read
    -- the bounded, immutable dictionary rows once per token and decision.
    -- Preserve their order, including a shorter prefix before a longer one.
    local rows = readings[token]
    if not rows then
      rows = {}
      env.memory:dict_lookup(token, false, 64)
      for entry in env.memory:iter_dict() do
        rows[#rows+1] = { text = entry.text, weight = entry.weight }
        if #rows == 64 then break end
      end
      readings[token] = rows
    end
    local matched = false
    for _, entry in ipairs(rows) do
      local word = entry.text
      if text:sub(position, position + #word - 1) == word then
        local edge = { text = word }
        value = value + env.lexical_score(word, entry.weight, token:sub(1, 2))
          + env.transition_score(previous, edge)
        previous, position = edge, position + #word
        matched = true
        break
      end
    end
    if not matched then return nil end
    offset = offset + #token
  end
  if position ~= #text + 1 or offset ~= #input then return nil end
  return value
end

-- An exact two-syllable dictionary entry has independent lexical support.
-- Compare it to a four-key glyph on the same reading-frequency scale. The
-- end-of-sentence shape prior is evidence for *boundaries*, not for deciding
-- an isolated homograph. A direct word gets half a bit. A
-- glyph with more than sqrt(2) times its evidence keeps the lead.
local function adjust(row, input, direct_word)
  if row.node then
    local node = row.node
    if direct_word and #input == 4 and node.count == 1 and node.edge.source == "canonical" then
      return node.lexical + node.context + (node.edge.word and 512 or 0)
    end
    return node.score
  end
  return row.lexical
end

local function score(row, input, direct_word)
  local value = adjust(row, input, direct_word) or -32768 * #input
  local node = row.node
  -- Credit agreement with the canonical segmentation. Verified shape and
  -- contextual reward remain in the path score even when providers disagree.
  if row.canonical then value = value + 1024 + math.min(2, row.complete or 0) * 3072 end
  if row.exact then
    -- Use assigned rank as a prior, with diminishing influence in a large
    -- homophone bucket. Keep frequency comparable for direct word collisions.
    local prior = math.floor(1024 * math.log(row.exact) / math.log(2))
    if #input == 4 and row.glyph then
      value = value - prior
    else
      value = math.max(value, -12288) + 4096 - prior
    end
  end
  if node then value = value + row.user end
  if row.learned then value = math.max(value, 0) end
  return value
end

-- For a four-key character/word collision the primary lexical winner is
-- stable even while the user selects other homographs. The remaining rows
-- still respond to their own observed choices.
local function protect_collision(input, rows, fixed)
  if #input ~= 4 or fixed[input] then return end
  local glyph, word
  for _, row in ipairs(rows) do
    local node = row.node
    if node and node.count == 1 and node.finish == 4
        and node.edge.source == "canonical" then
      local value = adjust(row, input, true)
      if row.glyph and row.exact == 1 then glyph = value end
      if node.edge.word and (not word or value > word.value) then
        word = { value = value, row = row }
      end
    end
  end
  if glyph and word and word.value > glyph then word.row.protected = true end
end

local function personalize(env, rows)
  local user = env.native.user_dict
  if not user then return end
  for _, row in ipairs(rows) do
    if row.node then
      env.user_lookup_count = env.user_lookup_count + 1
      local success, reward = pcall(env.joint.node_reward, row.node, user)
      if not success then
        for _, item in ipairs(rows) do if item.node then item.user = 0 end end
        env.engine.context:set_property("xhup_flow_learning_status", "storage_read_failed")
        env.learning_status = "storage_read_failed"
        return
      end
      row.user = reward
    end
  end
end

-- Optional session evidence belongs to this decision, before the query
-- receipt is created. It cannot move a partial or an assigned first choice.
local function session_evidence(input, rows, env)
  local context = env.engine.context
  if not context:get_option("context_ranker") then return end
  local state = require("xhup_flow.user_memory").get_state(context)
  if not state then return end
  local ranker = require("xhup_flow.context_ranker")
  local bound = math.min(#rows, env.bound or ranker.DEFAULT_BOUND)
  local head = {}
  for i = 1, bound do
    if rows[i].finish ~= rows[1].finish then break end
    head[i] = rows[i]
  end
  if #head < 2 then return end
  local order = ranker.bounded_reorder(head, state.last_commit, #head, env.hints, input, state.counts)
  if head[1].protected and order[1] ~= 1 then return end
  for i, index in ipairs(order) do rows[i] = head[index] end
end

function M.rank(input, segment, env, nodes, alternatives, bounded, clipped)
  local start, finish = segment.start, segment._end
  local rows, unique, pending, direct_words = {}, {}, {}, {}
  local function record(text, last)
    assert(text ~= "" and last > start and last <= finish, "invalid candidate span")
    local old = unique[text]
    if old then
      if old.finish == last then return old end
      if old.finish > last then return nil end
      old.removed = true
    end
    local row = { text = text, finish = last, serial = #rows + 1, protected = false }
    rows[#rows + 1], unique[text] = row, row
    return row
  end
  local function offer_node(node)
    -- The lattice already proved each span and surface. Expand a native
    -- phrase only for a requested row without a genuine lexical candidate.
    local row = record(node.surface, start + node.finish)
    if row and not row.node then
      row.node, row.user = node, 0
      if node.count == 1 and node.edge.source == "canonical" and node.edge.word then
        direct_words[row.finish] = true
      end
    end
  end
  for _, node in ipairs(nodes) do
    if node.finish == #input then offer_node(node)
    else pending[#pending + 1] = node end
  end

  -- Exhaust the exact table independently of beam admission. Even a rare
  -- spelling outside the lexical shortlist must remain directly selectable.
  if #input <= 8 then
    env.aliases:dict_lookup(input, false, 0)
    local index = 0
    for entry in env.aliases:iter_dict() do
      index = index + 1
      local row = record(entry.text, finish)
      row.exact, row.alias = index, entry
      row.glyph = count(entry.text) == 1
      row.protected = (#input == 1 and index == 1) or env.fixed_first[input] == entry.text
      row.type = "table"
    end
    if #input == 1 then assert(index == 1, "missing assigned shortcut") end
    if env.fixed_first[input] then
      assert(unique[env.fixed_first[input]] and unique[env.fixed_first[input]].protected,
             "missing fixed-first mapping")
    end
  end

  local readings = {}
  local function offer_native(candidate)
    if candidate.start ~= start or candidate._end <= start or candidate._end > finish then return end
    local kind = candidate.type
    if kind ~= "sentence" and kind ~= "table" and kind ~= "user_table" then return end
    local used = input:sub(1, candidate._end - start)
    if kind == "sentence" and not env.joint.attested_two_character(
        used, candidate.text, env.reverse, env.memory) then return end
    local row = record(candidate.text, candidate._end)
    if not row then return end
    if kind == "user_table" then row.learned = true end
    if not row.native or kind == "user_table" or
        (kind == "sentence" and not row.learned) then row.native = candidate end
    if not row.node and not row.lexical then
      row.lexical = lexical_score(used, candidate, env, readings)
    end
    -- A verified sequence of complete primary spellings is stronger evidence
    -- than splitting those keys into several ambiguous shortcuts.
    if kind == "sentence" and candidate.preedit then
      local words = 0
      for token in candidate.preedit:gmatch("[a-z]+") do
        if #token >= 4 then words = words + 1 end
      end
      row.complete = math.max(row.complete or 0, words)
    end
    row.canonical = true
  end
  local boundaries
  if #input > 1 then
    env.query_count = env.query_count + 1
    local translation = env.native:query(input, segment)
    if translation then
      for candidate in translation:iter() do
        if candidate.type == "completion" then break end
        offer_native(candidate)
        if candidate._end < finish then break end
      end
    end
    if #input > 4 then
      local full
      full, boundaries = alternatives(input, segment, env, 0, 0)
      for _, candidate in ipairs(full) do offer_native(candidate) end
    end
  end

  -- A shorter span can never change a complete decision. Preserve the
  -- frontier, but wait until the consumer reaches it to look up choices,
  -- build native objects or run additional boundary queries.
  local function batch(complete, first)
    local ranked = {}
    if not complete then
      if #input >= 3 then
        local rest = alternatives(input, segment, env, 1, 3, boundaries)
        for _, candidate in ipairs(rest) do offer_native(candidate) end
      end
      for _, node in ipairs(pending) do offer_node(node) end
    end
    for _, row in ipairs(rows) do
      if not row.removed and (row.finish == finish) == complete then
        ranked[#ranked + 1] = row
      end
    end
    if complete then protect_collision(input, ranked, env.fixed_first) end
    personalize(env, ranked)
    for _, row in ipairs(ranked) do
      row.score = score(row, input:sub(1, row.finish - start), direct_words[row.finish])
    end
    table.sort(ranked, before)
    -- Prefer the noun on its own. Keep the adverb frequency in longer paths
    -- and let actual user choices and session evidence take precedence.
    if complete and start == 0 and input == "lcui" and #ranked >= 2 then
      local a, b = ranked[1], ranked[2]
      if a.exact and b.exact and a.text == "老是" and b.text == "老师"
          and not a.protected and not a.learned and (a.user or 0) == 0 then
        ranked[1], ranked[2] = b, a
      end
    elseif complete and start == 0 and not clipped and #input > 1 and #ranked > 1
        and env.engine.context:get_option("neural_ranker") then
      require("xhup_flow.neural_ranker").reorder(ranked, #input, env.reverse, env.lexical_cache)
    end
    if first then session_evidence(input, ranked, env) end
    return ranked
  end

  local ranked, index, complete = batch(true, true), 0, true
  return function()
    index = index + 1
    if not ranked[index] and complete then
      ranked, index, complete = batch(false, index == 1), 1, false
    end
    local row = ranked[index]
    if not row then return end
    local candidate = row.native
    if not candidate and row.node then
      local path = env.joint.describe(input, row.node, start, false, false)
      candidate = env.joint.candidate(path, env.memory, env.native.lang_name, row.score)
    elseif not candidate then
      local phrase = Phrase(env.aliases, "table", start, row.finish, row.alias)
      phrase.preedit = input
      candidate = phrase:toCandidate()
    end
    if row.finish < finish then candidate.comment = "待续:" .. input:sub(row.finish - start + 1) end
    local origin = row.learned and "learned" or row.exact and "exact"
      or row.node and "lattice" or "lexical"
    return candidate, origin
  end, bounded
end

return M
