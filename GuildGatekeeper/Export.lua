-- Guild Gatekeeper: roster export as text, for Discord or a spreadsheet.
-- Pure formatting; the window (UI.lua) passes the rows shown, the columns
-- shown, and a function giving each cell's text.
local _, ns = ...

local Export = {}
ns.Export = Export

Export.FORMATS = {
    { key = "table", label = "Table (Discord)" },
    { key = "csv",   label = "CSV (spreadsheet)" },
}

-- Removes WoW color codes and textures, and anything that would break a line.
function Export.Plain(v)
    local s = tostring(v or "")
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", "")
    s = s:gsub("[\r\n\t]+", " ")
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function CsvField(s)
    if s:find('[",]') then return '"' .. s:gsub('"', '""') .. '"' end
    return s
end

-- UTF-8 aware length (names like "Arrôw" count as one character per letter).
local function Len(s)
    local _, n = s:gsub("[^\128-\191]", "")
    return n
end

local function Pad(s, width) return s .. string.rep(" ", width - Len(s)) end

-- columns: { {key, label}, ... }; cell(key, entry) -> text.
-- Returns the text and how many rows it has.
function Export.Build(entries, columns, cell, format)
    local grid = {}
    for i, e in ipairs(entries) do
        local row = {}
        for c, col in ipairs(columns) do row[c] = Export.Plain(cell(col.key, e)) end
        grid[i] = row
    end
    local lines = {}
    if format == "csv" then
        local head = {}
        for c, col in ipairs(columns) do head[c] = CsvField(col.label) end
        lines[1] = table.concat(head, ",")
        for _, row in ipairs(grid) do
            local out = {}
            for c, v in ipairs(row) do out[c] = CsvField(v) end
            lines[#lines + 1] = table.concat(out, ",")
        end
    else
        -- A code block, so Discord shows it in a monospace font with the
        -- columns lined up. Long cells are cut so one cell can't push
        -- every row wide.
        local MAX = 30
        local widths = {}
        for c, col in ipairs(columns) do widths[c] = Len(col.label) end
        for _, row in ipairs(grid) do
            for c, v in ipairs(row) do
                if Len(v) > MAX then
                    -- cut on a character boundary
                    local chars = {}
                    for ch in v:gmatch("[^\128-\191][\128-\191]*") do
                        if #chars == MAX - 1 then break end
                        chars[#chars + 1] = ch
                    end
                    v = table.concat(chars) .. "…"
                    row[c] = v
                end
                if Len(v) > widths[c] then widths[c] = Len(v) end
            end
        end
        local function Line(cells)
            local out = {}
            for c, v in ipairs(cells) do out[c] = c < #cells and Pad(v, widths[c]) or v end
            return (table.concat(out, "  "):gsub("%s+$", ""))
        end
        local head, rule = {}, {}
        for c, col in ipairs(columns) do
            head[c] = col.label
            rule[c] = string.rep("-", widths[c])
        end
        lines[1] = "```"
        lines[2] = Line(head)
        lines[3] = Line(rule)
        for _, row in ipairs(grid) do lines[#lines + 1] = Line(row) end
        lines[#lines + 1] = "```"
    end
    return table.concat(lines, "\n"), #grid
end
