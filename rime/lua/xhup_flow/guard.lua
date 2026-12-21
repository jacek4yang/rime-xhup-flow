-- On a failed translation, keep the composition editable. Do not let Space,
-- a menu key or punctuation in express_editor accidentally commit raw letters.
local function func(key, env)
  local context = env.engine.context
  if key:release() or not context:is_composing() or context:get_option("ascii_mode")
      or context:get_property("xhup_flow_joint_decoder_status") ~= "fault" then
    return 2
  end
  local code = key.keycode
  if not key:ctrl() and not key:alt() and not key:super()
      and ((code >= 32 and code <= 126 and (code < 97 or code > 122)) or code == 0xff0d) then
    return 1
  end
  return 2
end
return { func = func }
