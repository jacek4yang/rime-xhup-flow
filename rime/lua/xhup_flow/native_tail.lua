-- Sole Chinese translator. The native writer owns learning, never ordering.
local M = { MAX_INPUT = 128, MAX_EDGE = 32, CANDIDATES_PER_QUERY = 2,
  MAX_LEARNING_UPDATES = 65536, MAX_LEARNING_ELEMENTS = 64, MAX_ENCODER_PATHS = 32,
  MAX_LEARNING_TEXT_BYTES = 256, MAX_LEARNING_CODE_BYTES = 4096 }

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

local function fault(env, reason, segment)
  local context = env.engine and env.engine.context
  if context and context.set_property then
    context:set_property("xhup_flow_decision", "")
    context:set_property("xhup_flow_joint_decoder_status", "fault")
    context:set_property("xhup_flow_repair", reason .. ": check librime-lua and redeploy XHUP Flow")
  end
  if segment then
    pcall(function() segment.prompt = "〔联合解码不可用，请检查 Lua 插件并重新部署〕" end)
  end
end

local function open_dictionaries(env)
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
    assert(config:get_string("flow_lookup/dictionary") == "xhup_flow_user")
    assert(not config:get_list("flow_lookup/packs"))
    local prism = config:get_string("flow_lookup/prism")
    assert(not prism or prism == "xhup_flow_user")
    local index = require("xhup_flow.data.native_edges")
    assert(index.identity and index.identity == config:get_string("flow_lookup/compiled_index_id"))
    env.edge_lengths = index
    env.prefix_identity = assert(config:get_string("flow/mixed_prefix_index_id"))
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
  env.joint_ready, env.prefix_identity = nil, nil
  env.lexical_cache = nil
  env.policy, env.mixed_prefix, env.fixed_first = nil, nil, nil
  env.boundaries, env.boundary_count = nil, nil
end

-- Read-only single-row boundary evidence shares a lifetime with the
-- dictionary. Never cache the score or native candidate of a user choice.
local function boundary(env, code)
  local rows = env.lexical_cache.canonical
  if rows and rows[code] then return #rows[code] ~= 0 end
  if not env.boundaries or env.boundary_count == 512 then
    env.boundaries, env.boundary_count = {}, 0
  end
  local known = env.boundaries[code]
  if known ~= nil then return known end
  env.lookup_count = env.lookup_count + 1
  env.memory:dict_lookup(code, false, 1)
  local present = false
  for _ in env.memory:iter_dict() do present = true; break end
  env.boundaries[code] = present
  env.boundary_count = env.boundary_count + 1
  return present
end

local function plans(input, env)
  local n = #input
  local best, previous = { [0] = 0 }, {}
  for start = 0, n - 2 do
    if best[start] then
      local limit = math.min(M.MAX_EDGE, n - start)
      local lengths = env.edge_lengths[input:sub(start + 1, start + 2)] or ""
      for index = 1, #lengths do
        local length = lengths:byte(index)
        if length > limit then break end
        if boundary(env, input:sub(start + 1, start + length)) then
          local finish, cost = start + length, best[start] + 1
          if not best[finish] or cost < best[finish] then
            best[finish], previous[finish] = cost, start
          end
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

local function alternatives(input, segment, env, from, through, previous)
  local result, n = {}, #input
  previous = previous or plans(input, env)
  for tail = from, through do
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
            candidate.preedit = query
            -- Native quality is left unchanged. Structural boundary evidence
            -- supplies alternatives, not a calibrated lexical preference.
            result[#result + 1] = candidate
          end
          if visited == M.CANDIDATES_PER_QUERY then break end
        end
      end
    end
  end
  return result, previous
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

local function initialize(env)
  open_dictionaries(env)
  if env.native_error then return end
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
  env.model_identity = assert(config:get_string("flow/joint_model_id"))
  env.alias_identity = assert(config:get_string("flow/alias_index_id"))
  env.joint, env.policy = joint, require("xhup_flow.joint_policy")
  require("xhup_flow.context_ranker").init(env)
  env.joint_ready = true
end

-- Opening the large read-only alias prism is unnecessary for control keys.
-- This Memory has no writer, callback or user history. Validate its identity
-- before publishing any state, including a first single-letter query.
local function open_aliases(env)
  local legacy = env.memory.dict == nil
  local aliases = Memory(env.engine, env.engine.schema, "flow_aliases")
  assert(aliases.user_dict == nil)
  if not legacy then assert(aliases.dict and aliases.dict.loaded) end
  env.aliases = aliases
  env.reverse = ReverseDb("build/xhup_flow_alias_projection.reverse.bin")
  local identity = env.alias_identity
  assert(identity and #identity == 64 and env.reverse:lookup("__xhup_alias_identity__") == identity)
  -- Check the actual tables and reverse projection when loaded/name is
  -- not exposed by the binding. A missing capability does not waive identity.
  probe_legacy_tables(env, aliases, env.joint)
  env.lexical_cache = env.joint.readonly_cache(env.memory, aliases, env.reverse)
end

-- The native writer and its callback must be created on the owning Lua
-- state. A translation coroutine may be collected before session teardown.
function M.init(env)
  env.serial = 0
  if not pcall(initialize, env) or not env.joint_ready then
    fault(env, "initialization")
  end
end

local function search(input, segment, env, clipped)
  local joint = env.joint
  -- Only immutable projections are deferred. This leaves the frontend free
  -- to deliver startup control events. Every query, even one key, must
  -- successfully validate both projections before entering the policy.
  if not env.lexical_cache then open_aliases(env) end
  if not env.lexical_score then
    local prefixes = require("xhup_flow.prefix_index")
    env.mixed_prefix = assert(prefixes.open(require("xhup_flow.data.mixed_prefixes"), env.prefix_identity))
    local model = require("xhup_flow.data.joint_scores")
    assert(type(model.fixed_first) == "table")
    env.fixed_first = model.fixed_first
    env.lexical_score, env.transition_score, env.primary_full_code_split_penalty,
      env.transition_row = joint.scorer(model, env.model_identity)
  end
  local snapshot = env.lexical_cache.snapshot
  local result, stats
  if snapshot and snapshot.raw == input then
    result, stats = snapshot.result, snapshot.stats
  else
    local provider
    provider, stats = joint.lexicon(input, env.memory, env.aliases, env.reverse,
      env.edge_lengths, env.lexical_score, env.lexical_cache, env.primary_full_code_split_penalty,
      true, env.mixed_prefix, false, true)
    result = joint.search(input, provider, env.transition_score, true, env.transition_row, env.lexical_cache.frontier)
    assert(not result.reason)
    -- Only immutable lexical information survives an edit or a selection.
    env.lexical_cache.snapshot = {raw=input, result=result, stats=stats}
  end
  env.lookup_count = stats.lookups
  local bounded = stats.normalization_budget > 0 or stats.truncated > 0 or result.truncated_edges > 0
  return env.policy.rank(input, segment, env, result.paths, alternatives, bounded, clipped)
end

function M.func(input, segment, env)
  if not segment:has_tag("abc") then return end
  env.lookup_count, env.query_count, env.user_lookup_count = 0, 0, 0
  if not env.joint_ready or #input == 0 or input:find("[^a-z]")
      or segment._end - segment.start ~= #input then
    fault(env, env.joint_ready and "invalid input" or "initialization", segment)
    return
  end
  env.serial = env.serial + 1
  local context = env.engine.context
  local raw, span = input, segment
  if #raw > M.MAX_INPUT then
    raw = raw:sub(1, M.MAX_INPUT)
    span = Segment(segment.start, segment.start + #raw)
    span.tags = segment.tags
  end
  local ok, next_candidate, bounded = pcall(search, raw, span, env, #raw < #input)
  if not ok then fault(env, "query", segment); return end
  local first = true
  while true do
    local success, candidate, origin = pcall(next_candidate)
    if not success or (first and not candidate) then fault(env, "query", segment); return end
    if not candidate then break end
    if first then
      context:set_property("xhup_flow_repair", "")
      context:set_property("xhup_flow_joint_decoder_status",
        (bounded or #raw < #input) and "bounded" or "ready")
      -- Volatile, query-scoped evidence. No raw keys or durable event log.
      context:set_property("xhup_flow_decision", table.concat({
        env.serial, segment.start, #input, candidate._end, origin, candidate.text }, "|"))
      if env.learning_status ~= "ready" and env.learning_status ~= "off" then
        candidate.comment = "〔学习暂停〕 " .. (candidate.comment or "")
      end
      first = false
    end
    yield(candidate)
  end
end
return M
