-- Reviewed exact-code exceptions to the static-first menu. Do not infer a
-- global character-vs-word preference from incomparable frequency scales.
-- Each pair requires native replay before adding it here.
local overrides = {
  gvyt = { character = "鲑", word = "规约" },
}
local MAX_SCAN = 5

local function is_complete(candidate, code)
  return candidate.start == 0 and candidate._end == #code
end

local function filter(translation, env)
  local context = env.engine.context
  local code = context.input
  local policy = overrides[code]
  if not policy then
    for candidate in translation:iter() do yield(candidate) end
    return
  end
  local head, checked = {}, false
  for candidate in translation:iter() do
    if not checked then
      if #head == 0 and (candidate.text ~= policy.character
          or candidate.type ~= "table" or not is_complete(candidate, code)) then
        checked = true
        yield(candidate)
      else
        -- Once committed, the same exact native word may be furnished by
        -- Rime's learned table instead of the readonly dictionary.
        local match = candidate.text == policy.word and is_complete(candidate, code)
          and (candidate.type == "table" or candidate.type == "user_table")
        head[#head + 1] = candidate
        if match or #head == MAX_SCAN then
          -- Move only the verified whole word. Native candidate objects and
          -- the relative order of every other candidate are unchanged.
          if match then
            yield(candidate)
            head[#head] = nil
          end
          for _, pending in ipairs(head) do yield(pending) end
          checked = true
        end
      end
    else
      yield(candidate)
    end
  end
  if not checked then
    for _, pending in ipairs(head) do yield(pending) end
  end
end

return { func = filter }
