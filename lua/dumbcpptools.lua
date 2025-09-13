local M = {}

local default_settings = {
    switcher = function() return require("dumbswitcher")._get_switch_file(false) end,
    verbose = false
}

M.setup = function(opts)
    m.settings = vim.tbl_extend("force", default_settings, opts or {})
end

local ts_utils = require("nvim-treesitter.ts_utils")

local function _trim(s, left)
    local SPACE  = string.byte(" ")
    local TAB    = string.byte("\t")
    local NL     = string.byte("\n")
    local CR     = string.byte("\r")

    local len = #s
    local i = 1
    local c

    while i <= len do
        if left then
            c = s:byte(i)
        else
            c = s:byte(len - i + 1)
        end
        if c ~= SPACE and c ~= TAB and c ~= NL and c ~= CR then
            break
        end
        i = i + 1
    end

    if i == 1 then
        return s
    elseif i > len then
        return ""
    else
        if left then
            return s:sub(i)
        else
            return s:sub(1, len - i + 1)
        end
    end
end

local function trim(s)
    local ret = _trim(s, true)
    return _trim(ret, false)
end

local function get_first(tbl)
    if not tbl then return nil end
    local ret
    _, ret = next(tbl)
    return ret
end

local function _to_text(node, buf)
    return vim.treesitter.get_node_text(node, buf)
end

local function print_table(t)
    for i, v in ipairs(t) do
        print(i, ' => ', v)
    end
end

local function get_data(node, buf)
    local text = vim.treesitter.get_node_text(node, buf)
    if text then
        return node:type() .. ' $$ ' .. text
    else
        return node:type()
    end
end

local function recur(node, buf, ret, shift)
    if not node then return end
    for child in node:iter_children() do
        table.insert(ret, shift .. get_data(child, buf))
        recur(child, buf, ret, shift .. ' ')
    end
end

local function print_node(node, buf)
    local tr = {}
    recur(node, buf, tr, '')
    print_table(tr)
end

local function merge_tables(t1, t2, toend)
    if not toend then toend = true end
    for _, x in ipairs(t2) do
        if toend then
            table.insert(t1, x)
        else
            table.insert(t1, 1, x)
        end
    end
    return t1
end

local function log(text)
    if M.settings.verbose then
        print(text)
    end
end

local function find_parent(node, buf, cases)
    if not node then return nil, nil end
    local inode = node:parent()
    while inode do
        log('find parent ' .. node:type())
        for _, case in ipairs(cases) do
            if inode:type() == case then
                return inode, inode:type()
            end
        end
        inode = inode:parent()
    end
    return nil, nil
end

local function find_children(node, buf, cases, recursive)
    if not node then return {} end
    local ret = {}
    for child in node:iter_children() do
        for _, case in ipairs(cases) do
            if child:type() == case then
                table.insert(ret, child)
            end
        end
        if recursive then
            local sub = find_children(child, buf, cases, recursive)
            merge_tables(ret, sub)
        end
    end
    return ret
end

local function node_get_name(node, buf)
    if node:type() == 'function_definition' then
        return vim.treesitter.get_node_text(node, buf)
    elseif node:type() == 'class_specifier' or
           node:type() == 'struct_specifier' or
           node:type() == 'namespace_definition' then
        local identifiers = find_children(node, buf,
            {'identifier','type_identifier', 'namespace_identifier'}, false)
        local _, identifier = next(identifiers)
        if identifier then
            return vim.treesitter.get_node_text(identifier, buf)
        end
    end
end

local function collect_parents(node, buf, cases)
    local ret = {}
    if not node then return ret end
    node = find_parent(node, buf, cases)
    while node do
        table.insert(ret, 1, {node_get_name(node, buf), node:type()})
        node = find_parent(node, buf, cases)
    end
    return ret
end

local function collect_args(node, buf)
    local ret = {}
    local parameter_list
    _, parameter_list = next(find_children(node, buf, {'parameter_list'}, false))
    if not parameter_list then return ret end
    local declarations =
        find_children(parameter_list, buf, {'parameter_declaration'}, false)
    for _, declaration in ipairs(declarations) do
        local type = _to_text(declaration, buf)
        local i = type:reverse():find("[%s%*&]")
        if i then
            local pos = #type - i + 1
            type = trim(type:sub(1, pos))
        end
        if type then
            table.insert(ret, type)
        end
    end
    return ret
end

local function get_function_name(node, buf)
   local symbol_name
    _, symbol_name =
    next(find_children(
        node,
        buf,
        {'field_identifier', 'identifier', 'destructor_name'},
        false))
    if not symbol_name then
        print('Cannot find symbol name')
        return
    end
    return vim.treesitter.get_node_text(symbol_name, buf), symbol_name:type()
end

local function process_qualified_identifiers(node, buf)
    local namespace_ids = {}
    local symbol_name
    local symbol_type = nil
    local ret_name
    local qualified_identifier = get_first(find_children(node, buf, {'qualified_identifier'}, false))
    while qualified_identifier do
        local id = get_first(find_children(qualified_identifier, buf, {'namespace_identifier'}, false))
        if id then
            table.insert(namespace_ids, {_to_text(id, buf), 'class_specifier'})
        end
        symbol_name = get_first(find_children(qualified_identifier, buf, {'field_identifier', 'identifier', 'destructor_name'}, false))
        qualified_identifier = get_first(find_children(qualified_identifier, buf, {'qualified_identifier'}, false))
    end
    if symbol_name then
        ret_name = vim.treesitter.get_node_text(symbol_name, buf)
        symbol_type = symbol_name:type()
    end
    return namespace_ids, ret_name, symbol_type
end

local function table_has(t, element)
    for _, x in ipairs(t) do
        if x == x then return true end
    end
    return false
end

local function are_tables_equal(a, b, keep_order)
    if not keep_order then keep_order = true end
    if #a ~= #b then
        return false
    end
    if keep_order then
        for i, x in ipairs(a) do
            if b[i] ~= x then
                return false
            end
        end
    else
        for _, x in ipairs(a) do
            if not table_has(b, x) then
                return false
            end
        end
    end
    return true
end

local function calculate_parent_penalty(a, b)
    local ret = 0
    for _, parent in ipairs(a) do
        if not table_has(b, parent) then
            ret = ret + 1
        end
    end
    return ret
end

local function compare_symbols(a, b)
    --log("compare" .. vim.inspect(a) .. ' and ' .. vim.inspect(b))
    if a.name ~= b.name then
        --log("Names differ")
        return nil
    end
    if a.implementation ~= b.implementation then
        --log("implementation does not suite")
        return nil
    end
    if not are_tables_equal(a.args, b.args) then
        --log("args are different")
        return nil
    end
    local aparents = {}
    for _, x in ipairs(a.parents) do
        table.insert(aparents, x[0])
    end
    local bparents = {}
    for _, x in ipairs(b.parents) do
        table.insert(bparents, x[0])
    end
    local penalty = calculate_parent_penalty(aparents, bparents)
    penalty = penalty + calculate_parent_penalty(bparents, aparents)
    return penalty
end

local function get_function_information(fdec, buf)
    local search_symbol = {}
    if not fdec then
        return
    end

    search_symbol.implementation = false
    local fn = fdec:parent()
    if fn then
        local body = get_first(find_children(fn, buf, {'compound_statement'}, false))
        if body then search_symbol.implementation = true end
    end

    search_symbol.parents = collect_parents(
        fdec, buf,
        {'class_specifier',
         'struct_specifier',
         'namespace_definition'})

    local qparents
    qparents, search_symbol.name, search_symbol.type =
        process_qualified_identifiers(fdec, buf)
    merge_tables(search_symbol.parents, qparents)

    if not search_symbol.name then
        search_symbol.name, search_symbol.type = get_function_name(fdec, buf)
    end
    search_symbol.args = collect_args(fdec, buf)
    return search_symbol
end

local function find_implementation(search_symbol, buf)
    local query = vim.treesitter.query.parse("cpp", [[
    (function_declarator) @decl
    ]])

    local parser = vim.treesitter.get_parser(buf, "cpp")
    if not parser then return end
    local tree = parser:parse()[1]
    local root = tree:root()

    local min_penalty = 1000
    local ret_node = nil
    for _, node in query:iter_captures(root, 0, 0, -1) do
        local b = get_function_information(node, buf)
        local penalty = compare_symbols(search_symbol, b)
        if penalty == 0 then return node end
        if penalty and penalty < min_penalty then
            min_penalty = penalty
            ret_node = node
        end
    end
    return ret_node
end

local function cannot_find_error()
    print('Cannot find implementation')
end

local function _goto(implementation)
    local node = ts_utils.get_node_at_cursor()
    local fdec, _ = find_parent(node, 0, {'function_declarator'})
    if not fdec then cannot_find_error() end
    local search_symbol = get_function_information(fdec, 0)
    if not search_symbol then
        print('Cannot identify function to search')
        return false
    end
    search_symbol.implementation = implementation
    log('Looking for: ' .. vim.inspect(search_symbol))
    local ret = find_implementation(search_symbol, 0)
    if not ret then
        local source = M.settings.switcher()
        if not source then
            cannot_find_error()
            return
        end
        local buf = vim.fn.bufnr(source, true)
        local existed = vim.fn.buflisted(buf) == 1
        vim.fn.bufload(buf)
        ret = find_implementation(search_symbol, buf)
        if ret then
            vim.api.nvim_buf_delete(buf, { force = true })
            vim.cmd('edit ' .. source)
        else
            if not existed then
                vim.api.nvim_buf_delete(buf, { force = true })
            end
        end
    end
    if ret then
        local start_row, start_col, _, _ = ret:range()
        vim.api.nvim_win_set_cursor(0, { start_row + 1, start_col })
    else
        cannot_find_error()
    end
end

M.goto_implementation = function()
    _goto(true)
end

M.goto_declaration = function()
    _goto(false)
end

M.get_function_signature = function()
    local node = ts_utils.get_node_at_cursor()
    local fdef, _ = find_parent(node, 0, {'function_definition'})
    if not fdef then return nil end
    local fdec = get_first(find_children(fdef, 0, {'function_declarator'}, false))
    if not fdec then return nil end
    local info = get_function_information(fdec, 0)
    if not info then return nil end
    local ret = info.name .. '('
    local prefix = ''
    for _, x in ipairs(info.parents) do
        print(vim.inspect(x))
        if x[2] == 'class_specifier' or x[2] == 'struct_specifier' then
            prefix = prefix .. x[1] .. '::'
        end
    end
    if prefix ~= '' then
        ret = prefix .. ret
    end
    for _, x in ipairs(info.args) do
        ret = ret .. x .. ','
    end
    ret = ret:sub(1, -2) .. ')'
    return ret
end

return M
