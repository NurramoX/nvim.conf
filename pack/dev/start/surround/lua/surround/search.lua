-- Find a surrounding matching a composed-pattern spec near a reference region.
-- Ported from mini.surround's neighborhood/span engine: the ±n_lines window is
-- projected to a 1D string (lines joined with "\n"), patterns are matched in
-- that 1D space, and the best match is chosen per `search_method`.
local M = {}

-- Spans are end-exclusive (`from == to` is an empty span).
local function new_span(from, to)
    return { from = from, to = to == nil and from or (to + 1) }
end

local function get_line_cols(line_num)
    return vim.fn.getline(line_num):len()
end

-- Like string.find, but honors `^` anchors under a non-1 init and makes
-- `x.-y` matches as small as possible (so no covering, only next/prev/nearest).
local function string_find(s, pattern, init)
    init = init or 1
    if pattern:sub(1, 1) == "^" then
        if init > 1 then
            return nil
        end
        return string.find(s, pattern)
    end

    local check_left, _, prev = string.find(pattern, "(.)%.%-")
    local is_special = check_left ~= nil and prev ~= "%"
    if not is_special then
        return string.find(s, pattern, init)
    end

    local from, to = string.find(s, pattern, init)
    if from == nil then
        return
    end
    local cur_from, cur_to = from, to
    while cur_to == to do
        from, to = cur_from, cur_to
        cur_from, cur_to = string.find(s, pattern, cur_from + 1)
    end
    return from, to
end

-- Left/right sub-spans of `s` per an extraction pattern with 2 or 4 `()` captures.
local function extract_surr_spans(s, extract_pattern)
    local pos = { s:match(extract_pattern) }
    for _, p in ipairs(pos) do
        if type(p) ~= "number" then
            error("(surround) extraction pattern must yield 2 or 4 empty captures")
        end
    end
    if #pos == 2 then
        return { left = new_span(1, pos[1] - 1), right = new_span(pos[2], s:len()) }
    elseif #pos == 4 then
        return { left = new_span(pos[1], pos[2] - 1), right = new_span(pos[3], pos[4] - 1) }
    end
    error("(surround) extraction pattern must yield 2 or 4 empty captures")
end

local function flatten(t)
    local res = {}
    for _, v in ipairs(t) do
        if type(v) == "table" and not vim.is_callable(v) then
            for _, w in ipairs(v) do
                res[#res + 1] = w
            end
        else
            res[#res + 1] = v
        end
    end
    return res
end

-- Expand a composed pattern into concrete nested patterns (each level that is
-- an array of alternatives multiplies the result).
local function cartesian_product(arr)
    if not (type(arr) == "table" and #arr > 0) then
        return {}
    end
    arr = vim.tbl_map(function(x)
        return vim.islist(x) and x or { x }
    end, arr)

    local res, cur = {}, {}
    local process
    process = function(level)
        for i = 1, #arr[level] do
            table.insert(cur, arr[level][i])
            if level == #arr then
                table.insert(res, flatten(cur))
            else
                process(level + 1)
            end
            table.remove(cur, #cur)
        end
    end
    process(1)
    return res
end

-- Call `f` for every span in `line` matched by `nested_pattern`, descending
-- level by level (each level narrows into the previous match).
local function iterate_matched_spans(line, nested_pattern, f)
    local max_level = #nested_pattern
    local visited = {}

    local process
    process = function(level, level_line, level_offset)
        local pattern = nested_pattern[level]
        local next_span = function(s, init)
            return string_find(s, pattern, init)
        end
        if vim.is_callable(pattern) then
            next_span = pattern
        end

        local is_same_balanced = type(pattern) == "string" and pattern:match("^%%b(.)%1$") ~= nil
        local init = 1
        while init <= level_line:len() do
            local from, to = next_span(level_line, init)
            if from == nil then
                break
            end
            if level == max_level then
                local span = new_span(from + level_offset, to + level_offset)
                local id = string.format("%s_%s", span.from, span.to)
                if not visited[id] then
                    f(span)
                    visited[id] = true
                end
            else
                process(level + 1, level_line:sub(from, to), level_offset + from - 1)
            end
            init = (is_same_balanced and to or from) + 1
        end
    end

    process(1, line, 0)
end

local function is_span_covering(span, span_to_cover)
    if span == nil or span_to_cover == nil then
        return false
    end
    if span.from == span.to then
        return (span.from == span_to_cover.from) and (span_to_cover.to == span.to)
    end
    if span_to_cover.from == span_to_cover.to then
        return (span.from <= span_to_cover.from) and (span_to_cover.to < span.to)
    end
    return (span.from <= span_to_cover.from) and (span_to_cover.to <= span.to)
end

local function is_span_equal(a, b)
    if a == nil or b == nil then
        return false
    end
    return (a.from == b.from) and (a.to == b.to)
end

local function is_span_on_left(a, b)
    if a == nil or b == nil then
        return false
    end
    return (a.from <= b.from) and (a.to <= b.to)
end

local span_distance = {
    next = function(a, b)
        return math.abs(a.from - b.from)
    end,
    prev = function(a, b)
        return math.abs(a.to - b.to)
    end,
    near = function(a, b)
        return math.min(math.abs(a.from - b.from), math.abs(a.to - b.to))
    end,
}

local function is_better_covering_span(candidate, current, reference)
    local cand_cov = is_span_covering(candidate, reference)
    local cur_cov = is_span_covering(current, reference)
    if cand_cov and cur_cov then
        return (candidate.to - candidate.from) < (current.to - current.from)
    end
    if cand_cov and not cur_cov then
        return true
    end
    if not cand_cov and cur_cov then
        return false
    end
    return nil
end

local span_compare = {
    cover = function(candidate, current, reference)
        local res = is_better_covering_span(candidate, current, reference)
        if res ~= nil then
            return res
        end
        return false
    end,
    cover_or_next = function(candidate, current, reference)
        local res = is_better_covering_span(candidate, current, reference)
        if res ~= nil then
            return res
        end
        if not is_span_on_left(reference, candidate) then
            return false
        end
        if current == nil then
            return true
        end
        return span_distance.next(candidate, reference) < span_distance.next(current, reference)
    end,
    cover_or_prev = function(candidate, current, reference)
        local res = is_better_covering_span(candidate, current, reference)
        if res ~= nil then
            return res
        end
        if not is_span_on_left(candidate, reference) then
            return false
        end
        if current == nil then
            return true
        end
        return span_distance.prev(candidate, reference) < span_distance.prev(current, reference)
    end,
    cover_or_nearest = function(candidate, current, reference)
        local res = is_better_covering_span(candidate, current, reference)
        if res ~= nil then
            return res
        end
        if current == nil then
            return true
        end
        return span_distance.near(candidate, reference) < span_distance.near(current, reference)
    end,
}

local function is_better_span(candidate, current, reference, opts)
    if is_span_covering(reference, candidate) or is_span_equal(candidate, reference) then
        return false
    end
    return span_compare[opts.search_method](candidate, current, reference)
end

local function get_neighborhood(reference_region, n_neighbors)
    local from_line = reference_region.from.line
    local to_line = (reference_region.to or reference_region.from).line
    local line_start = math.max(1, from_line - n_neighbors)
    local line_end = math.min(vim.api.nvim_buf_line_count(0), to_line + n_neighbors)
    local neigh2d = vim.api.nvim_buf_get_lines(0, line_start - 1, line_end, false)
    for k, v in pairs(neigh2d) do
        neigh2d[k] = v .. "\n"
    end
    local neigh1d = table.concat(neigh2d, "")

    local pos_to_offset = function(pos)
        if pos == nil then
            return nil
        end
        local line_num, offset = line_start, 0
        while line_num < pos.line do
            offset = offset + neigh2d[line_num - line_start + 1]:len()
            line_num = line_num + 1
        end
        return offset + pos.col
    end

    local offset_to_pos = function(offset)
        if offset == nil then
            return nil
        end
        local line_num, line_offset = 1, 0
        while line_num <= #neigh2d and line_offset + neigh2d[line_num]:len() < offset do
            line_offset = line_offset + neigh2d[line_num]:len()
            line_num = line_num + 1
        end
        return { line = line_start + line_num - 1, col = offset - line_offset }
    end

    local region_to_span = function(region)
        if region == nil then
            return nil
        end
        local is_empty = region.to == nil
        local to = region.to or region.from
        return { from = pos_to_offset(region.from), to = pos_to_offset(to) + (is_empty and 0 or 1) }
    end

    local span_to_region = function(span)
        if span == nil then
            return nil
        end
        local res = { from = offset_to_pos(span.from) }
        if span.from < span.to then
            res.to = offset_to_pos(span.to - 1)
        end
        return res
    end

    return {
        n_neighbors = n_neighbors,
        ["1d"] = neigh1d,
        region_to_span = region_to_span,
        span_to_region = span_to_region,
    }
end

local function find_best_match(neigh, surr_spec, reference_span, opts)
    local best_span, best_nested, current_nested
    local f = function(span)
        if is_better_span(span, best_span, reference_span, opts) then
            best_span = span
            best_nested = current_nested
        end
    end

    for _, nested_pattern in ipairs(cartesian_product(surr_spec)) do
        current_nested = nested_pattern
        iterate_matched_spans(neigh["1d"], nested_pattern, f)
    end

    local extract_pattern
    if best_nested ~= nil then
        extract_pattern = best_nested[#best_nested]
    end
    return { span = best_span, extract_pattern = extract_pattern }
end

local function find_region_pair(surr_spec, opts)
    local reference_region, n_times, n_lines = opts.reference_region, opts.n_times, opts.n_lines
    if n_times == 0 then
        return nil
    end

    local neigh = get_neighborhood(reference_region, 0)
    local reference_span = neigh.region_to_span(reference_region)

    local find_next = function(cur_reference_span)
        local res = find_best_match(neigh, surr_spec, cur_reference_span, opts)
        if res.span == nil then
            if n_lines == 0 or neigh.n_neighbors > 0 then
                return {}
            end
            -- Translate the reference span into the extended neighborhood's
            -- coordinates: resolve it to a region on the OLD neighborhood
            -- first, then re-project once `neigh` points at the new window.
            local cur_reference_region = neigh.span_to_region(cur_reference_span)
            neigh = get_neighborhood(reference_region, n_lines)
            reference_span = neigh.region_to_span(reference_region)
            cur_reference_span = neigh.region_to_span(cur_reference_region)
            res = find_best_match(neigh, surr_spec, cur_reference_span, opts)
        end
        return res
    end

    local find_res = { span = reference_span }
    for _ = 1, n_times do
        find_res = find_next(find_res.span)
        if find_res.span == nil then
            return nil
        end
    end

    local function extract(span, extract_pattern)
        local s = neigh["1d"]:sub(span.from, span.to - 1)
        local local_spans = extract_surr_spans(s, extract_pattern)
        local off = span.from - 1
        local left, right = local_spans.left, local_spans.right
        return {
            left = { from = left.from + off, to = left.to + off },
            right = { from = right.from + off, to = right.to + off },
        }
    end

    local final = extract(find_res.span, find_res.extract_pattern)
    local outer = { from = final.left.from, to = final.right.to }

    if is_span_covering(reference_span, outer) then
        find_res = find_next(find_res.span)
        if find_res.span == nil then
            return nil
        end
        final = extract(find_res.span, find_res.extract_pattern)
        outer = { from = final.left.from, to = final.right.to }
        if is_span_covering(reference_span, outer) then
            return nil
        end
    end

    return {
        left = neigh.span_to_region(final.left),
        right = neigh.span_to_region(final.right),
    }
end

-- Public: find a surrounding for `surr_spec` (a composed pattern).
-- opts: { reference_region, n_lines, n_times, search_method }.
-- Returns { left = region, right = region } or nil.
function M.find(surr_spec, opts)
    if surr_spec == nil then
        return nil
    end
    return find_region_pair(surr_spec, opts)
end

-- Exposed for pure tests.
M._internal = {
    new_span = new_span,
    string_find = string_find,
    extract_surr_spans = extract_surr_spans,
    cartesian_product = cartesian_product,
    is_span_covering = is_span_covering,
    is_better_span = is_better_span,
    get_line_cols = get_line_cols,
}

return M
