local tools = require("dumbcpptools")

vim.api.nvim_create_user_command("DumbGoImplementation", function(opts)
    tools.goto_implementation()
end, { nargs = "?" })

vim.api.nvim_create_user_command("DumbGoDeclaration", function(opts)
    tools.goto_declaration()
end, { nargs = "?" })

