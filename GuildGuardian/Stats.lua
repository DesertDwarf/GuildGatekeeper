-- Guild Guardian: guild statistics for the Classes page (counting only; the
-- chart itself is drawn in UI.lua).
local _, ns = ...

local Stats = {}
ns.Stats = Stats

-- Counts members per class.
--   opts.onlineOnly: only members online now
--   opts.mainsOnly:  skip characters that are linked or declared alts, the
--                    same rule as the roster's "Mains only"
-- Returns a list of { classFile, className, count } sorted by count (most
-- first, then by name), and the number of members counted. Every class seen
-- in the guild is listed, even when the options leave it at 0, so a class
-- nobody is playing right now still shows. Classes nobody in the guild has
-- are left out (Forever and retail don't have the same classes).
function Stats.ClassCounts(members, opts)
    opts = opts or {}
    local byClass, list, total = {}, {}, 0
    for _, e in ipairs(members or {}) do
        local key = e.classFile
        if key then
            local row = byClass[key]
            if not row then
                row = { classFile = key, className = e.className or key, count = 0 }
                byClass[key] = row
                list[#list + 1] = row
            end
            local counted = (not opts.onlineOnly or e.online)
                and not (opts.mainsOnly and (e.mainGUID or e.declaredMain))
            if counted then
                row.count = row.count + 1
                total = total + 1
            end
        end
    end
    table.sort(list, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.className < b.className
    end)
    return list, total
end
