local M = {}
M.passed = 0
M.failed = 0
M.current = ""

local function fail(msg)
  error(msg, 3)
end

function M.describe(name, fn)
  print(name)
  M.current = name
  fn()
end

function M.it(name, fn)
  local ok, err = pcall(fn)
  if ok then
    M.passed = M.passed + 1
    print("  pass  " .. name)
  else
    M.failed = M.failed + 1
    print("  FAIL  " .. name)
    print("        " .. tostring(err))
  end
end

function M.eq(a, b, msg)
  if a ~= b then
    fail((msg or "expected equal") .. string.format(" (%s ~= %s)", tostring(a), tostring(b)))
  end
end

function M.neq(a, b, msg)
  if a == b then
    fail((msg or "expected not equal") .. " (" .. tostring(a) .. ")")
  end
end

function M.isTrue(v, msg)
  if not v then
    fail(msg or "expected true")
  end
end

function M.isFalse(v, msg)
  if v then
    fail(msg or "expected false")
  end
end

function M.isNil(v, msg)
  if v ~= nil then
    fail(msg or "expected nil")
  end
end

function M.notNil(v, msg)
  if v == nil then
    fail(msg or "expected a value")
  end
end

function M.summary()
  print(string.format("\n%d passed, %d failed", M.passed, M.failed))
  if M.failed > 0 then
    os.exit(1)
  end
end

return M
