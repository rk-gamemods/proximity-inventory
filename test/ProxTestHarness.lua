-- ProxTestHarness: Lightweight off-game test runner.
-- Run with: lua test/run_tests.lua

local ProxTestHarness = {}

ProxTestHarness.tests = {}
ProxTestHarness.passed = 0
ProxTestHarness.failed = 0
ProxTestHarness.errors = {}
ProxTestHarness.currentSuite = "default"

function ProxTestHarness.suite(name)
    ProxTestHarness.currentSuite = name
    print("\n=== Suite: " .. name .. " ===")
end

function ProxTestHarness.test(name, fn)
    local fullName = ProxTestHarness.currentSuite .. " > " .. name
    local ok, err = pcall(fn)
    if ok then
        ProxTestHarness.passed = ProxTestHarness.passed + 1
        print("  PASS: " .. name)
    else
        ProxTestHarness.failed = ProxTestHarness.failed + 1
        ProxTestHarness.errors[#ProxTestHarness.errors + 1] = { name = fullName, err = err }
        print("  FAIL: " .. name .. " -- " .. tostring(err))
    end
end

function ProxTestHarness.assertEqual(actual, expected, msg)
    if actual ~= expected then
        error((msg or "assertEqual") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
    end
end

function ProxTestHarness.assertTrue(val, msg)
    if not val then
        error((msg or "assertTrue") .. ": expected truthy, got " .. tostring(val), 2)
    end
end

function ProxTestHarness.assertFalse(val, msg)
    if val then
        error((msg or "assertFalse") .. ": expected falsy, got " .. tostring(val), 2)
    end
end

function ProxTestHarness.assertNil(val, msg)
    if val ~= nil then
        error((msg or "assertNil") .. ": expected nil, got " .. tostring(val), 2)
    end
end

function ProxTestHarness.assertNotNil(val, msg)
    if val == nil then
        error((msg or "assertNotNil") .. ": expected non-nil", 2)
    end
end

function ProxTestHarness.assertGte(actual, threshold, msg)
    if actual < threshold then
        error((msg or "assertGte") .. ": expected >= " .. tostring(threshold) .. ", got " .. tostring(actual), 2)
    end
end

function ProxTestHarness.assertLte(actual, threshold, msg)
    if actual > threshold then
        error((msg or "assertLte") .. ": expected <= " .. tostring(threshold) .. ", got " .. tostring(actual), 2)
    end
end

function ProxTestHarness.summary()
    print("\n=== Test Summary ===")
    print("Passed: " .. ProxTestHarness.passed)
    print("Failed: " .. ProxTestHarness.failed)
    print("Total:  " .. (ProxTestHarness.passed + ProxTestHarness.failed))
    if #ProxTestHarness.errors > 0 then
        print("\nFailures:")
        for _, e in ipairs(ProxTestHarness.errors) do
            print("  " .. e.name .. ": " .. tostring(e.err))
        end
    end
    return ProxTestHarness.failed == 0
end

return ProxTestHarness
