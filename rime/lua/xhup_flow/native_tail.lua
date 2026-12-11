-- One native learning owner; read-only lexical providers share its syllable IDs.
-- Joint search preserves overlapping key/text paths and native Phrase
-- identity. Unsupported APIs/configuration retain the bounded legacy planner.
-- Static exact-code priority is enforced by the unchanged primary translator.
local M = { MAX_INPUT = 128, MAX_EDGE = 32, HEAD = 5, CANDIDATES_PER_QUERY = 2,
  MAX_LEARNING_UPDATES = 65536, MAX_LEARNING_ELEMENTS = 64, MAX_ENCODER_PATHS = 32,
  MAX_LEARNING_TEXT_BYTES = 256, MAX_LEARNING_CODE_BYTES = 4096,
  MIN_JOINT_MARGIN = 2048 }

local function learning_status(env, status)
  env.learning_status = status
  local context = env.engine and env.engine.context
  if context and context.set_property then
    context:set_property("xhup_flow_learning_status", status)
  end
end

local function bound_learning(env)
  local config = env.engine.schema.config
  -- Refuse by default before inspecting storage or configuration.
  env.native.memorize_callback = function() return false end
  if not env.native.user_dict then
    learning_status(env, "storage_unavailable")
    return false
  end
  local tick = env.native.user_dict.tick
  if type(tick) ~= "number" then
    learning_status(env, "bounded_api_unavailable")
    return false
  end
  if tick < 0 or tick ~= tick or tick == math.huge then
    learning_status(env, "storage_unverified")
    return false
  end
  local limit = config:get_int("flow/learning_max_updates") or M.MAX_LEARNING_UPDATES
  limit = math.max(0, math.min(limit, M.MAX_LEARNING_UPDATES))
  local phrase_length = config:get_int("flow/max_phrase_length") or 20
  local homographs = config:get_int("flow/max_homographs") or 1
  if not env.native.memorize or phrase_length > 20 or phrase_length < 1 or homographs ~= 1
    or config:get_bool("flow/encode_commit_history") ~= false then
    error("unsupported bounded native learning API/configuration")
  end
  env.native.memorize_callback = function(native, entry)
    local ok, updated = pcall(function()
      local elements, tick = entry:get(), native.user_dict.tick
      if type(tick) ~= "number" or tick < 0 or tick ~= tick or tick == math.huge then
        learning_status(env, "storage_unverified"); return false
      end
      if #elements < 1 then return false end
      if #elements > M.MAX_LEARNING_ELEMENTS then
        learning_status(env, "commit_limit"); return false
      end
      local text_bytes, code_bytes, code_units = 0, 0, 0
      for _, element in ipairs(elements) do
        text_bytes = text_bytes + #element.text
        if text_bytes > M.MAX_LEARNING_TEXT_BYTES then
          learning_status(env, "commit_limit"); return false
        end
        local code, custom = element.code:print(), element.custom_code or ""
        code_bytes = code_bytes + #code + #custom
        if code_bytes > M.MAX_LEARNING_CODE_BYTES then
          learning_status(env, "commit_limit"); return false
        end
        if code:find("[^%d,]") or code:find(",,", 1, true)
          or code:sub(1, 1) == "," or code:sub(-1) == "," then
          learning_status(env, "storage_unverified"); return false
        end
        local numeric, spelled = 0, 0
        for _ in code:gmatch("%d+") do numeric = numeric + 1 end
        for _ in custom:gmatch("%S+") do spelled = spelled + 1 end
        local units = math.max(numeric, spelled)
        code_units = code_units + units
        if units == 0 or code_units > M.MAX_LEARNING_ELEMENTS then
          learning_status(env, "commit_limit"); return false
        end
      end
      -- Native TableEncoder's DFS visits at most 32 complete paths, regardless
      -- of max_homographs/max_phrase_length. History's zero-tick writes are off.
      local reserve = #elements + (#elements > 1 and M.MAX_ENCODER_PATHS or 0)
      if tick + reserve > limit then
        learning_status(env, "quota_exhausted"); return false
      end
      local result = native:memorize(entry)
      learning_status(env, result and "ready" or "storage_write_failed")
      return result
    end)
    if not ok then learning_status(env, "storage_unverified"); return false end
    return updated
  end
  learning_status(env, "ready")
  return true
end

function M.init(env)
  env.native, env.memory, env.native_error, env.edge_lengths = nil, nil, nil, nil
  env.joint_ready, env.aliases, env.reverse = nil, nil, nil
  env.lexical_score, env.transition_score = nil, nil
  env.primary_full_code_split_penalty = nil
  env.lexical_cache = nil
  if not Component or not Component.Translator then
    env.native_error = "native translator API unavailable"
    return
  end
  local config = env.engine.schema.config
  env.mixed_enabled = config:get_bool("flow/enable_mixed_words") == true
  env.mixed_search = config.get_string and config:get_string("flow/mixed_search")
  env.mixed_prefix = nil
  if env.mixed_enabled and (env.mixed_search == "indexed" or env.mixed_search == "incremental" or env.mixed_search == "frontier") then
    local index = require("xhup_flow.prefix_index")
    local ok, data = pcall(require, "xhup_flow.data.mixed_prefixes")
    if ok then
      env.mixed_prefix = index.open(data, config:get_string("flow/mixed_prefix_index_id"))
    end
  end
  env.ranking_policy = (config.get_string and config:get_string("flow/ranking_policy"))
    or "native-prefix-v1"
  -- Probe callback/disconnect on a READ-ONLY object first. Distro backports can
  -- expose TableTranslator yet omit UserDictionary.tick, so version/date or
  -- constructor presence alone is not sufficient evidence.
  if config:get_bool("flow_readonly/enable_user_dict") ~= false then
    learning_status(env, "readonly_config_unverified")
    env.native_error = "read-only fallback configuration unavailable"
    return
  end
  local bounded_api = type(Component.TableTranslator) == "function"
  local constructor = bounded_api and Component.TableTranslator or Component.Translator
  local ok, readonly = pcall(constructor, env.engine, "", "table_translator@flow_readonly")
  if not ok or not readonly then
    env.native_error = "native translator construction failed"
    return
  end
  env.native = readonly
  learning_status(env, "bounded_api_unavailable")
  if config:get_bool("flow/enable_user_dict") == false then
    learning_status(env, "off")
  elseif bounded_api then
    local safe = pcall(function()
      assert(type(readonly.memorize) == "function" and type(readonly.disconnect) == "function")
      readonly.memorize_callback = function() return false end
      assert(type(readonly.memorize_callback) == "function")
    end)
    if safe then
      local made, writer = pcall(constructor, env.engine, "", "table_translator@flow")
      if made and writer then
        env.native = writer
        local verified, bounded = pcall(bound_learning, env)
        if verified and bounded then
          readonly:disconnect()
        else
          -- Initialization is synchronous: the deny callback is installed before
          -- any commit can be processed. No fallback path may retain this writer.
          writer:disconnect()
          env.native = readonly
          if not verified then learning_status(env, "bounded_api_unavailable") end
        end
      else
        learning_status(env, "storage_unavailable")
      end
    end
  end
  if not Memory then env.native_error = "dictionary lookup API unavailable"; return end
  if config:get_bool("flow_lookup/enable_user_dict") ~= false then
    env.native_error = "read-only lookup configuration unavailable"; return
  end
  local ready, memory = pcall(Memory, env.engine, env.engine.schema, "flow_lookup")
  if ready and memory then
    env.memory = memory
    -- Only the generated, unmodified dictionary/prism profile may prune edges.
    -- Old schemas/APIs and custom dictionaries/packs retain exhaustive lookup.
    local indexed, lengths = pcall(function()
      if config:get_bool("flow_lookup/enable_compiled_index") ~= true
        or config:get_string("flow_lookup/dictionary") ~= "xhup_flow_user"
        or config:get_list("flow_lookup/packs") then return nil end
      local prism = config:get_string("flow_lookup/prism")
      if prism and prism ~= "xhup_flow_user" then return nil end
      local identity = config:get_string("flow_lookup/compiled_index_id")
      if not identity then return nil end
      local index = require("xhup_flow.data.native_edges")
      if index.identity == identity then return index end
    end)
    if indexed then env.edge_lengths = lengths end
  else env.native_error = "dictionary lookup construction failed" end
end

function M.fini(env)
  if env.native then
    -- Disconnect before clearing the callback; never reopen an unbounded writer.
    if env.native.disconnect then pcall(env.native.disconnect, env.native) end
    pcall(function() env.native.memorize_callback = nil end)
  end
  env.memory, env.native, env.edge_lengths = nil, nil, nil
  env.aliases, env.reverse, env.lexical_score, env.transition_score = nil, nil, nil, nil
  env.primary_full_code_split_penalty = nil
  env.joint_ready = nil
  env.lexical_cache = nil
  env.ranking_policy, env.mixed_enabled, env.mixed_prefix, env.mixed_search = nil, nil, nil, nil
end

local function plans(input, env)
  local n = #input
  local best, previous = { [0] = 0 }, {}
  env.lookup_count = 0
  for start = 0, n - 2 do
    if best[start] then
      local limit = math.min(M.MAX_EDGE, n - start)
      local lengths = env.edge_lengths and env.edge_lengths[input:sub(start + 1, start + 2)]
      local count = env.edge_lengths and (lengths and #lengths or 0) or (limit - 1)
      for index = 1, count do
        local length = lengths and lengths:byte(index) or (index + 1)
        if length > limit then break end
        -- Return type differs across librime-lua versions. Always inspect the
        -- iterator; consume at most one entry, never a corpus-wide enumeration.
        env.lookup_count = env.lookup_count + 1
        env.memory:dict_lookup(input:sub(start + 1, start + length), false, 1)
        for _entry in env.memory:iter_dict() do
          local finish, cost = start + length, best[start] + 1
          if not best[finish] or cost < best[finish] then
            best[finish], previous[finish] = cost, start
          end
          break
        end
      end
    end
  end
  return previous
end

local function query_for(input, finish, previous)
  local reversed, cursor = {}, finish
  while cursor > 0 do
    local start = previous[cursor]
    if not start then return nil end
    reversed[#reversed + 1] = input:sub(start + 1, cursor)
    cursor = start
  end
  local ordered = {}
  for i = #reversed, 1, -1 do ordered[#ordered + 1] = reversed[i] end
  return table.concat(ordered, " ")
end

local function alternatives(input, segment, env)
  local result, previous, n = {}, plans(input, env), #input
  local full_routes
  for tail = 0, 3 do
    local finish = n - tail
    -- Never replace standalone 2/3/4-key codes with a structural full-path plan.
    local query = finish >= 2 and (tail > 0 or n > 4)
      and query_for(input, finish, previous)
    if query then
      local virtual = Segment(segment.start, segment.start + #query)
      virtual.tags = segment.tags
      env.query_count = env.query_count + 1
      local translation = env.native:query(query, virtual)
      if translation then
        local visited = 0
        for candidate in translation:iter() do
          visited = visited + 1
          if candidate.start == segment.start and candidate._end == virtual._end then
            -- Keep the actual native Phrase/Sentence, NOT a ShadowCandidate.
            -- Native GetGenuineCandidate unwraps one shadow; quick_hint may add
            -- that one wrapper later. Nested shadows silently disable learning.
            candidate._end = segment.start + finish
            -- Preserve native type too: commit-history encoding recognizes
            -- native table/sentence types, not presentation-specific labels.
            if tail > 0 then candidate.comment = "待续:" .. input:sub(finish + 1) end
            candidate.preedit = query
            -- Native quality is left unchanged. Structural boundary evidence
            -- supplies alternatives, not a calibrated lexical preference.
            result[#result + 1] = candidate
            if tail == 0 and n >= 6 and env.edge_lengths and candidate.type == "sentence" then
              full_routes = full_routes or {}
              full_routes[#full_routes + 1] = {candidate=candidate, route=query}
            end
          end
          if visited == M.CANDIDATES_PER_QUERY then break end
        end
      end
    end
  end
  return result, full_routes
end

-- Evaluate only the already-returned complete native boundary proposals.
-- A shape tail must be verified by the authority (read-only canonical table),
-- and the new surface may only remove glyphs from the first automatic sentence.
local function shape_repair(base, proposals, env)
  if not utf8 or not utf8.codes or #base.text > 384 then return nil end
  for _, p in ipairs(proposals) do
    local candidate, query = p.candidate, p.route
    if #candidate.text < #base.text then
      local cursor, shaped = 1, {}
      local tokens = query:gmatch("%S+")
      for _, cp in utf8.codes(candidate.text) do
        local code = tokens()
        if not code or (#code ~= 2 and #code ~= 4) then cursor = nil; break end
        local glyph = utf8.char(cp)
        local _, last = base.text:find(glyph, cursor, true)
        if not last then cursor = nil; break end
        cursor = last + 1
        if #code == 4 then
          shaped[#shaped + 1] = {code, glyph}
        end
      end
      if cursor and #shaped > 0 and not tokens() then
        local attested = true
        for _, entry in ipairs(shaped) do
          local found, count = false, 0
          env.memory:dict_lookup(entry[1], false, 8)
          for row in env.memory:iter_dict() do
            if row.text == entry[2] then found = true; break end
            count = count + 1
            if count == 8 then break end
          end
          if not found then attested = false; break end
        end
        if attested then return candidate end
      end
    end
  end
end

local function joint_status(env, status)
  env.engine.context:set_property("xhup_flow_joint_decoder_status", status)
end

local function probe_legacy_tables(env, aliases, joint)
  local canonical, aliased = false, false
  env.memory:dict_lookup("ni", false, 1)
  for row in env.memory:iter_dict() do
    if row.text == "你" and row.code then
      local decoded = joint.decode(env.memory, row.code)
      local id = row.code:print()
      assert(#decoded == 1 and decoded[1] == "ni" and id:match("^%d+$"))
      assert(env.reverse:lookup("你"):match("%f[%w]ni!" .. id .. "!"))
      canonical = true
      break
    end
  end
  aliases:dict_lookup("ni", false, 1)
  for row in aliases:iter_dict() do if row.text == "你" then aliased = true; break end end
  assert(canonical and aliased, "legacy exact tables unavailable")
end

local function prepare_joint(env)
  if env.joint_ready ~= nil then return env.joint_ready end
  env.joint_ready = false
  local ready = pcall(function()
    local config = env.engine.schema.config
    assert(env.edge_lengths and env.memory and env.memory.user_dict == nil)
    local legacy = env.memory.dict == nil and type(env.memory.decode) == "function"
    if not legacy then
      assert(env.memory.dict and env.memory.dict.loaded)
      assert(type(env.memory.dict.decode) == "function")
    end
    assert(config:get_bool("flow_aliases/enable_user_dict") == false)
    assert(config:get_string("flow_aliases/dictionary") == "xhup_flow")
    assert(not config:get_list("flow_aliases/packs"))
    local prism = config:get_string("flow_aliases/prism")
    assert(not prism or prism == "xhup_flow")
    assert(type(DictEntry) == "function" and type(Phrase) == "function"
      and type(ReverseDb) == "function")
    if not legacy then
      assert(type(env.memory.lang_name) == "string" and env.memory.lang_name ~= ""
        and env.native.lang_name == env.memory.lang_name)
      assert(type(env.memory.dict.name) == "string"
        and env.native.dict.name == env.memory.dict.name and env.native.dict.loaded)
    else
      -- The old binding cannot expose loaded/name. Validate the configured
      -- dictionary and run a real exact lookup + ID round-trip below.
      assert(env.native.lang_name == nil and env.native.user_dict == nil)
      assert(config:get_string("flow_readonly/dictionary") == "xhup_flow_user")
      assert(not config:get_list("flow_readonly/packs"))
      local lookup_prism = config:get_string("flow_readonly/prism")
      assert(not lookup_prism or lookup_prism == "xhup_flow_user")
    end
    local joint = require("xhup_flow.joint_decoder")
    local lexical, transition, split_penalty, row = joint.scorer(nil, config:get_string("flow/joint_model_id"))
    local aliases = Memory(env.engine, env.engine.schema, "flow_aliases")
    assert(aliases.user_dict == nil)
    if not legacy then assert(aliases.dict and aliases.dict.loaded) end
    env.aliases = aliases
    env.reverse = ReverseDb("build/xhup_flow_alias_projection.reverse.bin")
    local identity = config:get_string("flow/alias_index_id")
    assert(identity and #identity == 64 and env.reverse:lookup("__xhup_alias_identity__") == identity)
    -- Check the actual tables and reverse projection when loaded/name is
    -- not exposed by the binding. A missing capability does not waive identity.
    if legacy then probe_legacy_tables(env, aliases, joint) end
    env.lexical_cache = joint.readonly_cache(env.memory, aliases, env.reverse)
    env.lexical_score, env.transition_score, env.transition_row = lexical, transition, row
    env.primary_full_code_split_penalty = split_penalty
  end)
  if ready then
    env.joint_ready = true
    joint_status(env, "ready")
  else
    env.aliases, env.reverse = nil, nil
    env.lexical_cache = nil
    joint_status(env, "configuration_or_api_unavailable")
  end
  return env.joint_ready
end

local function rank_joint_paths(joint, input, segment, env, nodes, first, last)
  local candidates, seen, paths = {}, {}, {}
  local best_score, next_score
  local best_shaped
  local personalization = true
  local user_dictionary = env.native.user_dict
  for index = first, last do
    local path = joint.describe(input, nodes[index], segment.start, false, user_dictionary ~= nil)
    path.user = 0
    if personalization and user_dictionary then
      env.user_lookup_count = env.user_lookup_count + 1
      local ok, reward = pcall(joint.user_reward, path, user_dictionary)
      if ok then path.user = reward
      else personalization = false end
    end
    path.score = path.score + path.user
    paths[#paths + 1] = path
  end
  if not personalization then
    for _, path in ipairs(paths) do path.score, path.user = path.score - path.user, 0 end
  end
  table.sort(paths, function(a, b)
    if a.finish ~= b.finish then return a.finish > b.finish end
    if a.score ~= b.score then return a.score > b.score end
    if a.node.count ~= b.node.count then return a.node.count < b.node.count end
    return a.tie < b.tie
  end)
  for rank, path in ipairs(paths) do
    local key = path.finish .. "\0" .. path.text
    if not seen[key] then
      local ordinal = rank + first - 1
      seen[key], path.rank = true, ordinal - 1
      candidates[#candidates + 1] = joint.candidate(
        path, env.memory, env.native.lang_name, 1000 - ordinal)
      if not best_score then best_score, best_shaped = path.score, path.node.shaped
      elseif not next_score then next_score = path.score end
    end
  end
  return candidates, best_score, next_score, personalization, best_shaped
end

local function joint_candidates(input, segment, env)
  local joint = require("xhup_flow.joint_decoder")
  local incremental = env.mixed_search == "frontier"
  local snapshot = incremental and env.lexical_cache and env.lexical_cache.snapshot
  local result, stats
  if snapshot and snapshot.raw == input then
    result, stats = snapshot.result, snapshot.stats
  else
    local provider
    provider, stats = joint.lexicon(input, env.memory, env.aliases, env.reverse,
      env.edge_lengths, env.lexical_score, env.lexical_cache, env.primary_full_code_split_penalty,
      env.mixed_enabled, env.mixed_prefix, env.mixed_search == "incremental", incremental)
    result = joint.search(input, provider, env.transition_score, env.mixed_enabled, env.transition_row)
    if incremental and env.lexical_cache then
      -- Only static search state. Rebuild native candidates and rescore user
      -- history on every invocation, including lazy partial results.
      env.lexical_cache.snapshot = {raw=input, result=result,
        stats={lookups=0, normalization_budget=stats.normalization_budget, truncated=stats.truncated}}
    end
  end
  local complete_count = 0
  while complete_count < #result.paths and result.paths[complete_count + 1].finish == #input do
    complete_count = complete_count + 1
  end
  env.user_lookup_count = 0
  local full, best_full_score, next_full_score, personalization, best_shaped =
    rank_joint_paths(joint, input, segment, env, result.paths, 1, complete_count)
  local pending
  if complete_count < #result.paths then
    -- Pending paths cannot outrank complete consumption. Materialize them only
    -- when the consumer reaches their menu position, retaining every frontier.
    -- A failed user read rolls back this ranking group, never prior valid reads.
    pending = function()
      local candidates, _, _, personalized = rank_joint_paths(
        joint, input, segment, env, result.paths, complete_count + 1, #result.paths)
      if not personalized then joint_status(env, "personalization_unavailable") end
      return candidates
    end
  end
  env.lookup_count = stats.lookups
  joint_status(env, not personalization and "personalization_unavailable"
    or ((stats.normalization_budget > 0 or stats.truncated > 0) and "bounded" or "ready"))
  local confident = best_full_score ~= nil and result.truncated_edges == 0
    and (next_full_score == nil or best_full_score - next_full_score >= M.MIN_JOINT_MARGIN)
  return full, pending, confident, best_shaped
end

-- Exact dictionary and learned phrases retain their native first-choice identity.
-- Only automatic sentences may yield to a distinct-text confidence margin in the
-- joint model; native quality is never compared numerically with joint scores.
local function complete_exact(candidate, segment)
  if candidate.start ~= segment.start or candidate._end ~= segment._end then return false end
  local ok, complete = pcall(function()
    local phrase = candidate:to_phrase()
    local entry = phrase and phrase.entry
    return entry and entry.remaining_code_length == 0
  end)
  return ok and complete
end

function M.func(input, segment, env)
  env.lookup_count, env.query_count, env.user_lookup_count = 0, 0, 0
  if not env.native then return end -- static primary remains available
  local first = true
  local joint
  local function emit(candidate)
    if first and env.learning_status and env.learning_status ~= "ready" and env.learning_status ~= "off"
      and env.engine.context:get_option("debug_candidate_annotations") then
      candidate.comment = (candidate.comment or "") .. "〔学习暂停: " .. env.learning_status .. "〕"
    end
    first = false
    yield(candidate)
  end
  env.query_count = 1
  local ok, base = pcall(env.native.query, env.native, input, segment)
  if not ok then env.native_error = "native query failed"; return end
  local supported = #input >= 2 and #input <= M.MAX_INPUT and env.memory
    and not input:find("[^a-z]") and segment._end - segment.start == #input
  local extra, full, used_joint, confident = {}, {}, false, false
  local pending_loader, best_shaped, reviewed
  local full_routes, promoted
  local context = env.engine.context
  if supported and context and context.get_option and context:get_option("joint_decoder")
    and prepare_joint(env) then
    local ready, complete, pending, certain, shaped = pcall(joint_candidates, input, segment, env)
    if ready then
      full, pending_loader, used_joint, confident, best_shaped = complete, pending, true, certain, shaped
    else
      joint_status(env, "query_failed")
    end
  end
  local want_alternatives = supported and (not used_joint or env.mixed_enabled) and #input >= 3
  local function load_alternatives()
    if not want_alternatives then return end
    want_alternatives = false
    local ready, candidates, proposals = pcall(alternatives, input, segment, env)
    if ready then extra, full_routes = candidates, proposals
    else env.native_error = "boundary lookup failed" end
  end
  -- For a complete joint menu, the native-boundary alternatives are appended
  -- after the existing head. Do not construct them until the consumer reaches
  -- that position. Keep exact eager fallback behavior for native-only input
  -- and when the joint candidate stream has no complete continuation.
  if env.mixed_search ~= "frontier" or not used_joint or (#full == 0 and not pending_loader) then
    load_alternatives()
  end
  if used_joint and env.mixed_enabled then
    joint = require("xhup_flow.joint_decoder")
    reviewed = {}
  end
  local function keep_native(candidate)
    if not reviewed or candidate.type ~= "sentence" or candidate.start ~= segment.start
        or candidate._end > segment._end or candidate._end <= segment.start then return true end
    local used = input:sub(1, candidate._end - segment.start)
    local key = used .. "\0" .. candidate.text
    local saved = reviewed[key]
    if saved ~= nil then return saved end
    local ok, allowed = pcall(joint.attested_two_character, used, candidate.text, env.reverse, env.memory)
    -- If evidence APIs are unavailable, don't change menu behavior.
    saved = not ok or allowed
    reviewed[key] = saved
    return saved
  end
  if #full == 0 and #extra == 0 and not pending_loader then
    if base then for candidate in base:iter() do if keep_native(candidate) then emit(candidate) end end end
    return
  end
  local full_appended = false
  local function append_full(start)
    if full_appended then return end
    for index = start or 1, #full do emit(full[index]) end
    full_appended = true
  end
  local collected, appended = 0, false
  local function append_alternatives()
    if appended then return end
    load_alternatives()
    if pending_loader then
      local ready, candidates = pcall(pending_loader)
      pending_loader = nil
      if ready then
        if env.mixed_enabled then
          for _, pending in ipairs(candidates) do extra[#extra + 1] = pending end
        else extra = candidates end
      else joint_status(env, "query_failed") end
    end
    for _, candidate in ipairs(extra) do if candidate ~= promoted and keep_native(candidate) then emit(candidate) end end
    appended = true
  end
  if base then
    for candidate in base:iter() do
      if keep_native(candidate) then
        if collected == 0 and not used_joint and full_routes and #full_routes > 0
            and candidate.type == "sentence" and candidate.start == segment.start
            and candidate._end == segment._end then
          local verified, repaired = pcall(shape_repair, candidate, full_routes, env)
          if verified and repaired then
            promoted = repaired
            emit(repaired)
          end
        end
        local can_promote = env.ranking_policy == "joint-confidence-v1"
          and confident
        if env.mixed_enabled then
          can_promote = env.ranking_policy == "joint-confidence-v1" and (best_shaped or 0) >= 2
        end
        local protect = candidate.type ~= "sentence" or not can_promote
          or (full[1] and full[1].text == candidate.text)
        if collected == 0 and used_joint and (complete_exact(candidate, segment)
            or (env.mixed_enabled and candidate._end == segment._end and candidate.type == "sentence")) then
          if protect then
            emit(candidate)
            append_full()
          else
            -- Promote only the confident winner. Keep the native alternative
            -- visible, rather than burying it behind the entire joint beam.
            emit(full[1])
            emit(candidate)
            append_full(2)
          end
        else
          append_full()
          emit(candidate)
        end
        collected = collected + 1
        if collected == M.HEAD then append_alternatives() end
      end
    end
  end
  append_full()
  append_alternatives()
end
return M
