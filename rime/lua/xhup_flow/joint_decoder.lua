-- Bounded key/text search. Nodes retain backpointers, not copied prefix strings.
-- Native storage and candidate construction remain outside this pure search.
local M = { max_input = 128, beam_width = 8,
  max_edge = 32, max_edges = 256, max_pending = 7 }
local mixed = require("xhup_flow.mixed_words")
local LOG_Q10 = 1024 / math.log(2)
local utf8_len = utf8 and utf8.len
local function count_glyphs(text)
  return (utf8_len and utf8_len(text)) or #mixed.characters(text)
end

-- Packed projection row: "\3 key \2 item \1 item ... \3 next-key ...".
-- Keys (sounds, words, "<s>") never contain the control delimiters, so a
-- plain find of "\3" .. key .. "\2" locates exactly one section. Rows decode
-- lazily on first access and memoize; values equal the historical table form.
local function packed_row(packed, key)
  local header = "\3" .. key .. "\2"
  local start = string.find(packed, header, 1, true)
  if not start then return nil end
  local from = start + #header
  local stop = string.find(packed, "\3", from, true) or #packed + 1
  local row = {}
  for item in string.gmatch(string.sub(packed, from, stop - 1), "[^\1]+") do
    local text, value = string.match(item, "^(.-)|(-?%d+)$")
    row[text] = tonumber(value)
  end
  return row
end

function M.scorer(data, identity)
  data = data or require("xhup_flow.data.joint_scores")
  assert(data.policy == "joint-frequency-context-shape-v3", "unsupported joint scoring policy")
  assert(type(identity) == "string" and data.identity == identity, "stale joint scoring model")
  assert(type(data.primary_full_code_split_penalty) == "number"
    and data.primary_full_code_split_penalty >= 0
    and data.primary_full_code_split_penalty <= 32768, "invalid shape compatibility cost")
  assert(type(data.characters_packed) == "string"
    and type(data.transitions_packed) == "string", "stale joint scoring model")
  local scale = LOG_Q10
  local offset = math.log(100000000) * scale - data.total_reward
  local character_rows, transition_rows = {}, {}
  local function transition_row(previous)
    local key = previous and previous.text or "<s>"
    local row = transition_rows[key]
    if row == nil then
      row = packed_row(data.transitions_packed, key) or false
      transition_rows[key] = row
    end
    return row
  end
  return function(text, weight, sound)
    local row = character_rows[sound]
    if row == nil then
      row = packed_row(data.characters_packed, sound) or false
      character_rows[sound] = row
    end
    local character = row and row[text] or nil
    if character then return character end
    return math.floor(weight * scale + offset)
  end, function(previous, edge)
    local row = transition_row(previous)
    return row and row[edge.text] or 0
  end, data.primary_full_code_split_penalty, transition_row
end

local INFINITY = math.huge
local function finite(value)
  return type(value) == "number" and value == value
    and value ~= INFINITY and value ~= -INFINITY
end

-- Reuse a settled beam only if every incoming transition is unchanged.
-- Re-query the lexical provider in its original order. Look-ahead, shape
-- affinity and the global probe quota can all change a prefix edge.
local function identical(left, right)
  if left == right then return true end
  if not left or #left ~= #right then return false end
  for i=1, math.min(#left, M.max_edges) do
    local a, b = left[i], right[i]
    if a ~= b then
      if a.keys ~= b.keys or a.text ~= b.text or a.source ~= b.source
          or a.lexical ~= b.lexical or a.compatibility ~= b.compatibility
          or a.native_key ~= b.native_key or a.word ~= b.word
          or a.final_shape ~= b.final_shape or a.glyph_exact4 ~= b.glyph_exact4
          or a.shape_evidence ~= b.shape_evidence then return false end
      if a.codes ~= b.codes then
        if not a.codes or not b.codes or #a.codes ~= #b.codes then return false end
        for j=1,#a.codes do if a.codes[j] ~= b.codes[j] then return false end end
      end
    end
  end
  return true
end

local function settled_prefix(raw, edges_at, transition, row, old, beams, queried)
  if old.row ~= row or old.transition ~= transition or not old.raw then return 0 end
  -- Terminal and interior deduplication have different rules. Neither
  -- the old nor the new terminal can ever be reused.
  local common, limit = 0, math.min(#raw, #old.raw) - 1
  while common < limit and raw:byte(common+1) == old.raw:byte(common+1) do
    if old.beams[common] then
      local edges = edges_at(common)
      queried[common] = edges
      if not identical(old.queried[common], edges) then break end
    end
    common = common + 1
  end
  for i=1,common do beams[i] = old.beams[i] end
  return common
end

-- edges_at(start) returns bounded lexical alternatives, in deterministic order.
-- Each edge owns keys/text/source/codes/lexical; transition(previous, edge)
-- supplies a contextual score. Callbacks are deterministic and must not mutate
-- retained edges.
-- start/finish are zero-based raw-key offsets, never virtual query offsets.
function M.search(raw, edges_at, transition, strict, transition_row, frontier)
  local n = #raw
  if n == 0 or n > M.max_input or raw:find("[^a-z]") then
    return { paths = {}, reason = "unsupported_input", truncated_edges = 0 }
  end
  local root = { finish = 0, score = 0, lexical = 0, context = 0, compatibility = 0,
    count = 0, serial = 0, word = false, fully_shaped = true, shaped = 0 }
  local beams = { [0] = { root } }
  local serial, truncated = 0, 0
  local width = strict and M.beam_width * 2 or M.beam_width
  if not (strict and transition_row) then frontier = nil end
  local queried = frontier and {}
  local stable = frontier and settled_prefix(raw, edges_at, transition, transition_row,
    frontier, beams, queried) or 0
  for start = 0, n - 1 do
    local beam = beams[start]
    if beam then
      local edges = (queried and queried[start]) or edges_at(start)
      if queried then queried[start] = edges end
      local rows
      truncated = truncated + math.max(0, #edges - M.max_edges)
      local last_keys, finish, valid_keys
      for i = 1, math.min(#edges, M.max_edges) do
        local edge = edges[i]
        if i == 1 or edge.keys ~= last_keys then
          local length = #edge.keys
          finish = start + length
          valid_keys = length > 0 and length <= M.max_edge and finish <= n
            and raw:sub(start + 1, finish) == edge.keys
          last_keys = edge.keys
        end
        local compatibility = (edge.compatibility or 0) + (strict and edge.final_shape and 12288 or 0)
        if valid_keys and finish <= stable and finite(edge.lexical) and finite(compatibility) then
          -- Generated transition rows contain only finite integer rewards.
          -- Preserve traversal order even for predecessors pruned by score.
          serial = serial + #beam
        elseif valid_keys and finite(edge.lexical) and finite(compatibility) then
          if transition_row and not rows then
            rows = {}
            for j=1,#beam do rows[j] = transition_row(beam[j].edge) end
          end
          local target = beams[finish]
          if not target then target = {}; beams[finish] = target end
          local target_count = #target
          local last_previous, context, valid_context
          for j = 1, #beam do
            local previous = beam[j]
            -- At this offset, the incoming beam is sorted by score. If even
            -- the maximum possible score here is strictly below the score of
            -- the last retained node, no later predecessor can enter.
            -- Strict comparison leaves tie-breaking and dedup untouched.
            -- joint_scores.rs caps all generated transition rewards at 2048.
            if rows and target_count == width and
                previous.score + edge.lexical + 2048 + compatibility < target[width].score then
              serial = serial + #beam - j + 1
              break
            end
            if j == 1 or previous.edge ~= last_previous then
              if rows then
                context = rows[j] and rows[j][edge.text] or 0
              else
                context = transition and transition(previous.edge, edge) or 0
              end
              valid_context = finite(context)
              last_previous = previous.edge
            end
            if valid_context then
              local score = previous.score + edge.lexical + context + compatibility
              local count = previous.count + 1
              serial = serial + 1
              -- The second admission test can only differ after surface
              -- deduplication, and deduplication requires can_enter.
              local original_worst = target[target_count]
              if target_count < width or score > original_worst.score
                  or (score == original_worst.score and count < original_worst.count) then
                local word = previous.word or edge.word == true
                local fully_shaped = previous.fully_shaped and edge.glyph_exact4 == true
                -- All-single splices are only valid when each glyph is explicit.
                local admissible = not strict or finish < n or count == 1 or word or fully_shaped
                local surface = strict and admissible
                  and ((previous.surface or "") .. edge.text) or nil
                if surface then
                  for q, existing in ipairs(target) do
                    -- Preserve last-word transition state, shape state and learning code
                    -- across interior positions. The final candidate is only one surface.
                    if existing.surface == surface and (finish == n
                        or (existing.edge.text == edge.text and existing.edge.native_key == edge.native_key
                          and existing.word == word and existing.fully_shaped == fully_shaped)) then
                      if score > existing.score or (score == existing.score and count < existing.count) then
                        table.remove(target, q)
                        target_count = target_count - 1
                      else admissible = false end
                      break
                    end
                  end
                end
                local worst = target[target_count]
                if admissible and (target_count < width or score > worst.score
                  or (score == worst.score and count < worst.count))
                  and score > -INFINITY and score < INFINITY then
                  local shaped = previous.shaped + (edge.shape_evidence or 0)
                  local position = target_count + 1
                  while position > 1 do
                    local retained = target[position - 1]
                    if score < retained.score or (score == retained.score and count >= retained.count) then
                      break
                    end
                    position = position - 1
                  end
                  local node
                  if target_count == width then
                    -- finish > start: this beam has not expanded, so its evicted
                    -- node cannot be an ancestor. Never recycle an expanded node.
                    node = target[target_count]
                    target[target_count] = nil
                    node.previous, node.edge, node.finish = previous, edge, finish
                    node.score, node.count, node.serial = score, count, serial
                    node.word, node.fully_shaped, node.shaped = word, fully_shaped, shaped
                    node.surface = surface
                    node.lexical = previous.lexical + edge.lexical
                    node.context = previous.context + context
                    node.compatibility = previous.compatibility + compatibility
                  else
                    node = { previous = previous, edge = edge, finish = finish,
                      score = score, count = count, serial = serial,
                      word = word, fully_shaped = fully_shaped, shaped = shaped, surface = surface,
                      lexical = previous.lexical + edge.lexical,
                      context = previous.context + context,
                      compatibility = previous.compatibility + compatibility }
                    target_count = target_count + 1
                  end
                  table.insert(target, position, node)
                end
                end
            end
          end
        end
      end
    end
  end
  local paths = {}
  -- Keep each recent complete frontier, even when another path consumes a new
  -- ambiguous tail key. A valid prefix is not an implicit commit boundary.
  for finish = n, math.max(1, n - M.max_pending), -1 do
    local beam = beams[finish]
    if beam then
      for rank = 1, #beam do paths[#paths + 1] = beam[rank] end
    end
  end
  if frontier then
    frontier.raw, frontier.beams, frontier.queried = raw, beams, queried
    frontier.transition, frontier.row = transition, transition_row
  end
  return { paths = paths, truncated_edges = truncated, reused = stable }
end

-- Native emission retains segmentation/source metadata in node backpointers.
-- Expand diagnostic arrays only when requested, not for every menu alternative.
function M.describe(raw, node, start, diagnostics, need_user_key)
  local edges, keys, texts, codes = {}, {}, {}, {}
  local native_keys = (diagnostics ~= false or need_user_key) and {} or nil
  local sources, spans
  if diagnostics ~= false then sources, spans = {}, {} end
  local current = node
  while current.edge do
    edges[#edges + 1] = current.edge
    current = current.previous
  end
  local offset = start or 0
  for i = #edges, 1, -1 do
    local edge = edges[i]
    keys[#keys + 1], texts[#texts + 1] = edge.keys, edge.text
    if spans then
      sources[#sources + 1] = edge.source
      spans[#spans + 1] = { start = offset, finish = offset + #edge.keys }
    end
    offset = offset + #edge.keys
    for _, code in ipairs(edge.codes or {}) do codes[#codes + 1] = code end
    if native_keys then
      if edge.native_key then native_keys[#native_keys + 1] = edge.native_key
      else native_keys = nil end
    end
  end
  return { start = start or 0, finish = offset, remaining = raw:sub(node.finish + 1),
    keys = keys, words = texts, sources = sources, spans = spans, codes = codes,
    text = table.concat(texts), preedit = table.concat(keys, " "),
    canonical_key = native_keys and table.concat(native_keys) or nil,
    lexical = node.lexical, context = node.context, score = node.score,
    compatibility = node.compatibility,
    tie = node.serial, node = node }
end

-- FIFO of immutable dictionary rows only: never native candidates, user rows,
-- scores, budget decisions or beam state. Replaced with the schema env.
local CACHE_ENTRIES, CACHE_ROWS, CACHE_BYTES = 512, 2048, 262144
function M.readonly_cache(memory, aliases, reverse)
  assert(memory.user_dict == nil and aliases.user_dict == nil, "cache must be read-only")
  return { memory = memory, aliases = aliases, reverse = reverse,
    canonical = {}, static = {}, projection = {},
    glyph_groups = {}, mixed_plans = {}, frontier = {},
    queue = {}, head = 1, count = 0, rows = 0, bytes = 0 }
end

local function remember(shared, index, code, items, bytes, rows)
  if not bytes then
    bytes = #code
    for _, item in ipairs(items) do
      bytes = bytes + #item.text + #(item.sound or "") + #(item.spelling or "")
    end
  end
  rows = rows or #items
  if rows > CACHE_ROWS or bytes > CACHE_BYTES then return end
  while shared.count >= CACHE_ENTRIES or shared.rows + rows > CACHE_ROWS
    or shared.bytes + bytes > CACHE_BYTES do
    local old = shared.queue[shared.head]
    old.index[old.code] = nil
    shared.queue[shared.head] = nil
    shared.head = shared.head % CACHE_ENTRIES + 1
    shared.count = shared.count - 1
    shared.rows, shared.bytes = shared.rows - old.rows, shared.bytes - old.bytes
  end
  local tail = (shared.head + shared.count - 1) % CACHE_ENTRIES + 1
  shared.queue[tail] = { index = index, code = code, items = items, bytes = bytes, rows = rows }
  index[code] = items
  shared.count = shared.count + 1
  shared.rows, shared.bytes = shared.rows + rows, shared.bytes + bytes
end

-- Older bundled librime-lua exposes the same native ID decoder directly
-- on Memory. Use that binding, not guessed IDs or approximate code matches.
function M.decode(memory, code)
  if memory.dict and type(memory.dict.decode) == "function" then
    return memory.dict:decode(code)
  end
  return memory:decode(code)
end

-- Query-local normalization budgets remain identical on cold and warm caches.
function M.lexicon(raw, memory, aliases, reverse, lengths, score, shared, split_penalty, mixed_enabled, indexed_prefix, incremental, reuse_plan)
  split_penalty = split_penalty or 0
  assert(finite(split_penalty) and split_penalty >= 0, "invalid shape compatibility cost")
  assert(memory.user_dict == nil and aliases.user_dict == nil, "lexical lookup must be read-only")
  assert(not shared or (shared.memory == memory and shared.aliases == aliases and shared.reverse == reverse),
    "cache dictionary owner mismatch")
  local canonical, static, normalized = {}, {}, {}
  -- A key can have spent only a normalization probe (false), or have
  -- already reached the canonical dictionary (true). Both affect budgets.
  local charged, recording = {}, nil
  local tail_probe, observed, templates
  local function check_tail(code)
    -- Only the final four-key probe can charge a key before this walk.
    -- Track where changing that lookup would change a budget decision.
    if recording and #code == 4 then
      observed = observed or {}
      observed[code] = true
    end
    return code == tail_probe
  end
  -- Compatibility depends on the following keys. Never reuse a penalized edge
  -- at a position without the same primary full-code evidence (or vice versa).
  local prepared = {
    plain = { canonical = {}, static_alias = {}, spelled_alias = {}, mixed_word = {} },
    split = { canonical = {}, static_alias = {}, spelled_alias = {}, mixed_word = {} },
  }
  local prepared_count = 0
  local stats = { lookups = 0, reverse = 0, rows = 0, normalization_budget = 0, truncated = 0 }
  local normalization_left = 0
  local function lookup(owner, cache, code, bound)
    local cached = cache[code]
    if cached then return cached end
    if recording and owner == memory then recording[code] = true end
    local index = shared and (owner == memory and shared.canonical or shared.static)
    local remembered = index and index[code]
    if remembered then
      cache[code] = remembered
      return remembered
    end
    local items, examined = {}, 0
    local sound = owner == memory and code:sub(1, 2) or nil
    local last_id, spelling
    owner:dict_lookup(code, false, bound)
    stats.lookups = stats.lookups + 1
    for entry in owner:iter_dict() do
      examined = examined + 1
      stats.rows = stats.rows + 1
      local native_code = owner == memory and entry.code or nil
      local id = native_code and native_code:print() or nil
      if owner ~= memory or id:match("^%d+$") then
        if id and id ~= last_id then
          local decoded = M.decode(memory, native_code)
          assert(#decoded == 1 and type(decoded[1]) == "string"
            and decoded[1]:match("^[a-z]+$"), "invalid canonical spelling")
          spelling, last_id = decoded[1], id
        end
        local text = entry.text
        items[#items + 1] = { text = text, weight = entry.weight,
          id = id and tonumber(id) or nil, sound = sound, spelling = spelling,
          glyph_count = count_glyphs(text) }
      end
      -- Only eight accepted rows form lexical edges. Alias eligibility uses the
      -- separately verified 64-row projection, not this materialized shortlist.
      if #items == (mixed_enabled and (owner == memory and 24 or 12) or 8) or examined >= bound then break end
    end
    cache[code] = items
    if shared then remember(shared, index, code, items) end
    return items
  end
  local function projected_rows(text)
    local cached = shared and shared.projection[text]
    if cached then return cached end
    stats.reverse = stats.reverse + 1
    local items = {}
    for value in reverse:lookup(text):gmatch("%S+") do
      if #items == 8 then break end
      local code, id, weight = value:match("^([a-z]+)!(%d+)!(.+)$")
      if not code then code = value:match("^([a-z]+)!x$") end
      assert(code, "invalid canonical projection record")
      if id then
        id, weight = tonumber(id), tonumber(weight)
        assert(id >= 0 and id <= 2147483647 and finite(weight), "invalid canonical projection value")
        local entry = DictEntry()
        local native_code = entry.code
        native_code:push(id)
        local decoded = M.decode(memory, native_code)
        assert(#decoded == 1 and decoded[1] == code, "stale canonical projection ID")
      end
      items[#items + 1] = { text = text, spelling = code, id = id,
        weight = weight, sound = code:sub(1, 2) }
    end
    if shared then remember(shared, shared.projection, text, items) end
    return items
  end
  local function exact_text(text)
    local cached = normalized[text]
    if cached ~= nil then return cached or nil end
    local best
    for _, item in ipairs(projected_rows(text)) do
      local code = item.spelling
      -- Replay cold-query quotas even when immutable projection rows are cached.
      if not canonical[code] and charged[code] == nil and not check_tail(code) then
        if normalization_left == 0 then
          stats.normalization_budget = stats.normalization_budget + 1
          return nil -- A budget miss is not a dictionary miss; do not cache it.
        end
        normalization_left = normalization_left - 1
        charged[code] = false
        if recording then recording[code] = false end
      end
      if item.id and (not best or item.weight > best.weight) then best = item end
    end
    normalized[text] = best or false
    return best
  end
  local token_cache, prefix_cache, word_cache = {}, {}, {}
  local query_groups = {}
  local common, plans = 0, nil
  if reuse_plan and indexed_prefix and mixed_enabled and shared and #raw >= 5 and #raw <= M.max_input then
    if shared.plan_index ~= indexed_prefix or shared.plan_lengths ~= lengths then
      shared.plan_index, shared.plan_lengths = indexed_prefix, lengths
      shared.mixed_raw, shared.mixed_plans = nil, {}
    end
    local previous = shared.mixed_raw or ""
    local n = math.min(#raw, #previous)
    while common < n and raw:byte(common + 1) == previous:byte(common + 1) do common = common + 1 end
    plans = shared.mixed_plans
    shared.mixed_raw = raw
    -- A new suffix can invalidate layers that were not reached this time.
    -- Drop them here so a later edit cannot revive an obsolete frontier.
    for start, layers in pairs(plans) do
      if start + 4 > common then
        plans[start] = nil
      else
        for depth = #layers, 1, -1 do
          if layers[depth].right <= common then break end
          layers[depth] = nil
        end
      end
    end
  elseif shared and reuse_plan then
    shared.mixed_raw, shared.mixed_plans = nil, {}
  end
  local raw_prefix = indexed_prefix
  -- Pure immutable prefix membership. A bounded memo is independent of
  -- native dictionary/word-probe quotas, and owned by this schema's index.
  if plans and shared.prefix_owner ~= raw_prefix then
    shared.prefix_owner, shared.prefix_memo, shared.prefix_count = raw_prefix, {}, 0
  end
  if raw_prefix then
    indexed_prefix = function(code)
      local hit = prefix_cache[code]
      if hit ~= nil then return hit end
      local memo = plans and shared.prefix_memo
      if memo then
        hit = memo[code]
        if hit ~= nil then
          prefix_cache[code] = hit
          return hit
        end
      end
      hit = raw_prefix(code)
      if memo then
        if shared.prefix_count == 4096 then
          memo = {}; shared.prefix_memo, shared.prefix_count = memo, 0
        end
        memo[code] = hit
        shared.prefix_count = shared.prefix_count + 1
      end
      prefix_cache[code] = hit
      stats.prefix_probes = (stats.prefix_probes or 0) + 1
      return hit
    end
  end
  local function glyph_groups(code, n)
    local saved = query_groups[code]
    if saved then return saved end
    -- Replay query-local canonical/alias lookup ordering even with reuse.
    -- Later word probes/normalization are allowed to observe only these
    -- query-local lookups, not whether immutable groups were cached.
    local native_rows, alias_rows
    if n == 1 then
      alias_rows = lookup(aliases, static, code, 12)
    else
      local native_lengths = lengths[code:sub(1, 2)] or ""
      if native_lengths:find(string.char(n), 1, true) then
        native_rows = lookup(memory, canonical, code, 64)
        if n >= 3 then alias_rows = lookup(aliases, static, code, 12) end
      end
    end
    local memo = (incremental or reuse_plan) and shared and shared.glyph_groups
    if memo and memo[code] then
      stats.reused_glyph_groups = (stats.reused_glyph_groups or 0) + 1
      query_groups[code] = memo[code]
      return query_groups[code]
    end
    local groups = {}
    local count, bytes = 0, #code
    local function offered(item, sound)
      if not sound or not sound:match("^[a-z][a-z]$") or item.glyph_count ~= 1 then return end
      local glyphs = groups[sound] or {}
      if not glyphs[item.text] then
        bytes, count = bytes + #item.text + #sound, count + 1
      end
      glyphs[item.text], groups[sound] = true, glyphs
    end
    if n == 1 then
      for _, item in ipairs(alias_rows) do
        if item.glyph_count == 1 then
          for _, spelling in ipairs(projected_rows(item.text)) do
            if spelling.id and #spelling.spelling == 2 then offered(item, spelling.sound) end
          end
        end
      end
    elseif native_rows then
      local sound = code:sub(1, 2)
      for _, item in ipairs(native_rows) do
        if item.spelling == code then offered(item, sound) end
      end
      for _, item in ipairs(alias_rows or {}) do offered(item, sound) end
    end
    local readings, result = {}, {}
    for reading in pairs(groups) do readings[#readings + 1] = reading end
    table.sort(readings)
    for _, reading in ipairs(readings) do
      result[#result + 1] = { sound = reading, glyphs = groups[reading] }
    end
    query_groups[code] = result
    if memo then remember(shared, memo, code, result, bytes, count) end
    return result
  end
  local function tokens(start)
    if token_cache[start] then return token_cache[start] end
    local edges = {}
    for n = 1, math.min(4, #raw - start) do
      local code = raw:sub(start + 1, start + n)
      for _, item in ipairs(glyph_groups(code, n)) do
        edges[#edges + 1] = { sound = item.sound, glyphs = item.glyphs, finish = start + n,
          span = n, shape = math.max(0, n - 2), one = n == 1 and 1 or 0 }
      end
    end
    token_cache[start] = edges
    return edges
  end
  local function prefix(code, budget)
    if prefix_cache[code] ~= nil then return prefix_cache[code] end
    if budget.left <= 0 then return false end
    budget.left = budget.left - 1
    stats.lookups = stats.lookups + 1
    local hit = memory:dict_lookup(code, true, 1) and true or false
    prefix_cache[code] = hit
    return hit
  end
  local function words(code, budget)
    if word_cache[code] then return word_cache[code] end
    -- Only reuse work already charged by this query. A warm session must
    -- not change the search frontier by skipping a logical probe.
    if indexed_prefix and not indexed_prefix(code) then return {} end
    if not canonical[code] and not charged[code] and not check_tail(code) then
      if budget.left <= 0 then return {} end
      budget.left = budget.left - 1
    end
    local items = lookup(memory, canonical, code, 64)
    if items.mixed_rows then
      word_cache[code] = items.mixed_rows
      return items.mixed_rows
    end
    local rows = {}
    for _, item in ipairs(items) do
      if item.spelling == code then
        local glyphs = mixed.characters(item.text)
        if #glyphs * 2 == #code then
          rows[#rows + 1] = {text=item.text, weight=item.weight, id=item.id,
            sound=item.sound, spelling=item.spelling, glyphs=glyphs}
        end
      end
    end
    items.mixed_rows = rows
    word_cache[code] = rows
    return rows
  end
  local primary_seen = {}
  local function primary_at(start)
    if primary_seen[start] ~= nil then return primary_seen[start] or nil end
    local code = raw:sub(start + 1, start + 4)
    local lens = lengths[code:sub(1, 2)] or ""
    if #code == 4 and split_penalty > 0 and lens:find("\4", 1, true) then
      local first = lookup(aliases, static, code, 12)[1]
      if first and first.glyph_count == 1 then
        if start == #raw - 4 then tail_probe = code end
        for _, item in ipairs(lookup(memory, canonical, code, 64)) do
          if item.text == first.text then primary_seen[start] = item.text; return item.text end
        end
      end
    end
    primary_seen[start] = false
    return nil
  end
  -- Reuse only a consecutive walk from offset zero. A suffix can alter
  -- canonical probe counts even far from the edit: the final shape is
  -- looked up at the first offset. Only reuse steps whose budget tests
  -- are independent of the changed lookahead.
  -- The log lives for one edit and contains no mutable dictionary objects.
  local prior, walk
  if plans and #raw > 10 then
    prior = shared.walk
    walk = { score = score, index = raw_prefix, lengths = lengths, penalty = split_penalty }
    if not prior or prior.score ~= score or prior.index ~= raw_prefix
        or prior.lengths ~= lengths or prior.penalty ~= split_penalty then prior = nil end
    shared.walk = walk
  elseif shared then shared.walk = nil end
  local total_mixed_probes = 224
  return function(start)
    if walk then
      if #walk == 0 then
        if start == 0 then
          primary_at(#raw - 4)
          -- Keep this precharge separate. A later direct read must still
          -- be recorded, even when it happens to touch the same key.
          if tail_probe then canonical[tail_probe] = nil end
        else prior = nil end
        walk.tail = tail_probe
      end
      local old = prior and prior[#walk+1]
      if old and old.start == start and old.right < common
          and (prior.tail == tail_probe or not old.observed
            or not (old.observed[prior.tail] or old.observed[tail_probe])) then
        for code, native in pairs(old.charges) do charged[code] = native end
        -- Restore the exact first spelling and prepared-edge limit, also
        -- for mixed words with more than one possible native reading.
        if old.templates then
          for _, edge in ipairs(old.templates) do
            local bucket = edge.split and prepared.split or prepared.plain
            bucket[edge.source][edge.slot] = edge
          end
          prepared_count = prepared_count + #old.templates
        end
        stats.normalization_budget, stats.truncated = old.missed, old.truncated
        stats.reused_edges = (stats.reused_edges or 0) + 1
        total_mixed_probes = old.remaining
        walk[#walk+1] = old
        return old.edges
      end
      prior, recording = nil, {}
    end
    normalization_left = 32
    local edges = {}
    local remaining = #raw - start
    local native_lengths = lengths[raw:sub(start + 1, start + 2)] or ""
    local primary = primary_at(start)
    local final_start = #raw - 4
    local final_glyph = final_start >= start and primary_at(final_start) or nil
    local seen = {}
    local function add(code, text, codes, weight, source, fallback_score, sound, native_key, shape, internal_cost)
      local key = code .. "\0" .. text .. (shape and ":" .. shape or "")
      if seen[key] then return end
      local split = primary and (#code < 4 or (#code == 4 and text ~= primary))
      -- A mixed word that consumes several characters does not prove the first
      -- exact four-key glyph was split correctly. If the code has a different
      -- prefix glyph, preserve the existing exact-shape compatibility prior.
      local displaces = primary and shape and text:sub(1, #primary) ~= primary
      if displaces then split = true end
      local cache = (split and prepared.split or prepared.plain)[source]
      local displaces_tail = final_glyph and start < final_start and start + #code == #raw
        and text:sub(-#final_glyph) ~= final_glyph
      local final_shape = final_glyph and start == final_start and #code == 4 and text == final_glyph
      local cache_key = key .. (displaces and ":strong" or "") .. (internal_cost and ":" .. internal_cost or "")
        .. (displaces_tail and ":tail" or "") .. (final_shape and ":final" or "")
      local edge = cache[cache_key]
      if not edge then
        local glyph_count = count_glyphs(text)
        local lexical = fallback_score or score(text, weight, sound)
        if not finite(lexical) then return end
        edge = { keys = code, text = text,
          codes = type(codes) == "number" and { codes } or codes,
          lexical = lexical, compatibility = -(split and split_penalty or 0) - (internal_cost or 0)
            - (displaces_tail and split_penalty or 0),
          source = source, native_key = native_key,
          final_shape = final_shape,
          word = glyph_count > 1,
          glyph_exact4 = #code == 4 and glyph_count == 1,
          shape_evidence = shape or (glyph_count == 1 and math.max(0, #code - 2) or 0) }
        if prepared_count < 1024 then
          cache[cache_key] = edge
          if recording then
            templates = templates or {}
            edge.split, edge.slot = split, cache_key
            templates[#templates+1] = edge
          end
          prepared_count = prepared_count + 1
        end
      end
      seen[key] = true
      edges[#edges + 1] = edge
    end
    -- Native edges come first, preserving their exact canonical syllable IDs
    -- when a static spelling denotes the same text.
    for i = 1, #native_lengths do
      local length = native_lengths:byte(i)
      if length <= remaining and length <= M.max_edge then
        local code = raw:sub(start + 1, start + length)
        local items = lookup(memory, canonical, code, 64)
        for j = 1, math.min(8, #items) do
          local item = items[j]
          add(code, item.text, item.id, item.weight, "canonical", nil, item.sound, item.spelling .. " ")
        end
      end
    end
    -- The frozen static dictionary is the authoritative read-only alias index.
    -- PRIMARY includes five-key spellings; it is not restricted to four keys.
    for length = 1, math.min(5, remaining) do
      local code = raw:sub(start + 1, start + length)
      for ordinal, item in ipairs(lookup(aliases, static, code, 12)) do
        if ordinal > 8 then break end
        if not seen[code .. "\0" .. item.text] then
          local canonical_item = exact_text(item.text)
          if canonical_item then
            add(code, item.text, canonical_item.id, canonical_item.weight,
              "static_alias", nil, canonical_item.sound, canonical_item.spelling .. " ")
          elseif #item.text <= 128 then
            local codes, lexical, characters, spellings = {}, 0, {}, {}
            for character in item.text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
              local primitive = exact_text(character)
              if not primitive or #codes == 32 then codes = {}; break end
              codes[#codes + 1] = primitive.id
              characters[#characters + 1] = character
              spellings[#spellings + 1] = primitive.spelling .. " "
              lexical = lexical + score(character, primitive.weight, primitive.sound)
            end
            if #codes > 0 and table.concat(characters) == item.text then
              add(code, item.text, codes, nil, "spelled_alias", lexical, nil, table.concat(spellings))
            end
          end
        end
      end
    end
    if mixed_enabled and total_mixed_probes > 0 then
      local steps = math.min(total_mixed_probes, mixed.max_probes)
      local budget = { left = steps }
      local plan
      if plans then
        plan = plans[start] or {}
        plans[start] = plan
      end
      for _, hit in ipairs(mixed.collect(raw, start, tokens, words, prefix, budget, stats, indexed_prefix, plan, common)) do
        local item = hit.item
        local benefit = math.min(hit.shape, 10) * 768
        local penalty, spans = 0, hit.path
        local glyphs = item.glyphs
        for i = #glyphs, 1, -1 do
          local at = spans.previous.finish
          local glyph = at ~= start and primary_at(at)
          if glyph and (spans.finish - at < 4 or glyphs[i] ~= glyph) then
            penalty = penalty + split_penalty * 2
          end
          spans = spans.previous
        end
        add(hit.code, item.text, item.id, item.weight, "mixed_word",
          score(item.text, item.weight, item.sound) + benefit, item.sound, item.spelling .. " ", hit.shape, penalty)
      end
      total_mixed_probes = total_mixed_probes - steps + budget.left
    end
    if walk then
      -- Cover absent as well as present spellings. Never reuse a terminal
      -- edge, a clipped token window, or a truncated mixed continuation
      -- that could have extended into the edited suffix.
      local right = start + 5
      for i=1,#native_lengths do
        right = math.max(right, start + native_lengths:byte(i))
      end
      local layers = plans[start]
      if layers and #layers > 0 then right = math.max(right, layers[#layers].right) end
      walk[#walk+1] = { start = start, right = right, edges = edges, charges = recording,
        missed = stats.normalization_budget, truncated = stats.truncated,
        remaining = total_mixed_probes, observed = observed, templates = templates }
      recording, observed, templates = nil, nil, nil
    end
    return edges
  end, stats
end

-- An open two-character composition needs two actual character readings.
-- A whole-word reverse hit also proves the surface. A suggested sentence
-- alone cannot establish a split, especially across an incomplete tail.
function M.attested_two_character(raw, text, reverse, memory)
  local chars = mixed.characters(text)
  if #chars ~= 2 then return true end
  if reverse:lookup(text):find("%S") then return true end
  local function verifies(code, glyph)
    memory:dict_lookup(code, false, 32)
    local visited = 0
    for item in memory:iter_dict() do
      visited = visited + 1
      if item.text == glyph then return true end
      if visited == 32 then break end
    end
    return false
  end
  for boundary = math.max(2, #raw - 4), math.min(4, #raw - 2) do
    if verifies(raw:sub(1, boundary), chars[1]) and verifies(raw:sub(boundary + 1), chars[2]) then
      return true
    end
  end
  return false
end

local function native_entry(path)
  assert(#path.codes > 0 and #path.codes <= 1024, "native code budget exceeded")
  local entry = DictEntry()
  -- Code() returns a shared-pointer wrapper. This getter supplies the Code
  -- value required by DictEntry.code on supported native bindings.
  local code = entry.code
  for _, id in ipairs(path.codes) do
    assert(id >= 0 and id % 1 == 0, "invalid native syllable")
    code:push(id)
  end
  entry.text, entry.code, entry.weight = path.text, code, path.score
  return entry
end

-- Query the native serialized key prefix, not an unbounded homophone bucket.
-- A trailing space + TAB separates canonical syllables from the target text.
-- Predictive mode makes the native limit apply even to exact code matches.
-- Only a byte-exact code/text record with an actual commit can affect ranking.
local function reward(dictionary, count, code, text, score)
  assert(count > 0 and count <= 1024, "native code budget exceeded")
  assert(type(code) == "string" and code:byte(-1) == 32, "missing canonical user key")
  local found = dictionary:lookup_words(code .. "\t" .. text, true, 1)
  for learned in found:iter() do
    if learned.text == text and learned.custom_code == code
      and learned.remaining_code_length == 0 and learned.commit_count > 0
      and finite(learned.weight) then
      -- Reuse librime's decayed user probability, including its native exact
      -- credibility. No second persistence ledger or invented commit counter.
      return math.max(0, math.floor(learned.weight * LOG_Q10) - score)
    end
    break
  end
  return 0
end

function M.user_reward(path, dictionary)
  if not dictionary then return 0 end
  return reward(dictionary, #path.codes, path.canonical_key, path.text, path.score)
end

function M.node_reward(node, dictionary)
  -- Use the same canonical chunks as describe(). Do not cache user
  -- evidence in the lattice, including when a query repeats after a commit.
  local current, chunks, count = node, {}, 0
  while current.edge do
    local edge = current.edge
    chunks[current.count] = assert(edge.native_key, "missing canonical user key")
    count = count + #edge.codes
    current = current.previous
  end
  return reward(dictionary, count, table.concat(chunks), node.surface, node.score)
end

-- Real Phrase identity; the sole writer receives the ordinary native commit.
function M.candidate(path, memory, language, quality)
  assert(memory.user_dict == nil and
    ((memory.lang_name ~= nil and memory.lang_name == language)
      or (language == nil and memory.dict == nil and type(memory.decode) == "function")),
    "native language/readonly mismatch")
  local entry = native_entry(path)
  local phrase = Phrase(memory, "phrase", path.start, path.finish, entry)
  phrase.preedit, phrase.quality = path.preedit, quality
  local candidate = phrase:toCandidate()
  if path.remaining ~= "" then candidate.comment = "待续:" .. path.remaining end
  path.native_candidate, path.native_language = candidate, language
  return candidate
end

return M
