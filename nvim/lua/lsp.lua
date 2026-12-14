local border = "rounded"

local function close_lsp_popups()
  local closed = false

  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(win) and vim.w[win].lsp_floating_bufnr then
      vim.api.nvim_win_close(win, false)
      closed = true
    end
  end

  local ok, docs = pcall(require, "noice.lsp.docs")
  if ok then
    for _, message in pairs(docs._messages or {}) do
      if message:win() then
        docs.hide(message)
        closed = true
      end
    end
  end

  return closed
end

vim.keymap.set("n", "<Esc>", close_lsp_popups, { silent = true, nowait = true, desc = "Close LSP popup" })

vim.keymap.set("n", "<leader>k", function()
  vim.lsp.buf.hover()
end)
vim.keymap.set("n", "<leader>e", function()
  vim.diagnostic.open_float(nil, { focus = false, scope = "cursor", border = border })
end)

local function has_lsp_definition()
  return #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/definition" }) > 0
end

local function goto_definition()
  if has_lsp_definition() then
    vim.lsp.buf.definition()
  else
    vim.cmd.normal({ "gd", bang = true })
  end
end

vim.keymap.set("n", "gd", goto_definition)
vim.keymap.set("n", "gD", function()
  vim.cmd.vsplit()
  goto_definition()
end)

vim.keymap.set("n", "gi", vim.lsp.buf.implementation)
vim.keymap.set("i", "<C-k>", function()
  vim.lsp.buf.signature_help()
end)
vim.keymap.set("n", "gr", vim.lsp.buf.references)
vim.keymap.set("n", "gR", ":vsplit<cr>:lua vim.lsp.buf.references()<cr>")
vim.keymap.set("n", "[d", function()
  vim.diagnostic.jump({ count = -1, severity = { min = vim.diagnostic.severity.WARN } })
end)
vim.keymap.set("n", "]d", function()
  vim.diagnostic.jump({ count = 1, severity = { min = vim.diagnostic.severity.WARN } })
end)
vim.keymap.set("n", "<leader>cr", vim.lsp.buf.rename)
vim.keymap.set("n", "<leader>ca", function()
  vim.lsp.buf.code_action()
end)
vim.keymap.set("n", "<leader>lt", vim.lsp.buf.type_definition)
vim.keymap.set("n", "<leader>lT", ":vsplit<cr>:lua vim.lsp.buf.type_definition()<cr>")

local capabilities = vim.tbl_deep_extend(
  "force",
  vim.lsp.protocol.make_client_capabilities(),
  require("cmp_nvim_lsp").default_capabilities()
)
capabilities.textDocument.completion.completionItem.snippetSupport = true

local typescript_diagnostics_group =
  vim.api.nvim_create_augroup("TypeScriptPullDiagnostics", { clear = true })

local function is_typescript_client(client)
  return client and (client.name == "tsgo" or client.name == "ts7" or client.name == "tsrs")
end

local function refresh_typescript_diagnostics(bufnr, client_id)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  local client = vim.lsp.get_client_by_id(client_id)
  if not is_typescript_client(client) then
    return
  end

  if not client:supports_method("textDocument/diagnostic") then
    return
  end

  client:request("textDocument/diagnostic", {
    textDocument = vim.lsp.util.make_text_document_params(bufnr),
  }, nil, bufnr)
end

vim.lsp.config("*", {
  capabilities = capabilities,
})

vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if client then
      client.server_capabilities.semanticTokensProvider = nil
    end

    if is_typescript_client(client) then
      refresh_typescript_diagnostics(args.buf, client.id)
      vim.api.nvim_clear_autocmds({ buffer = args.buf, group = typescript_diagnostics_group })

      vim.api.nvim_create_autocmd({ "BufEnter", "BufWritePost" }, {
        buffer = args.buf,
        group = typescript_diagnostics_group,
        callback = function()
          refresh_typescript_diagnostics(args.buf, client.id)
        end,
      })
    end
  end,
})

vim.lsp.config("lua_ls", {
  settings = {
    Lua = {
      completion = {
        callSnippet = "Replace",
      },
      diagnostics = {
        globals = { "vim" },
      },
      workspace = { checkThirdParty = false },
    },
  },
})

vim.lsp.config("oxlint", {
  settings = {
    -- In pull-diagnostics mode, oxlint expects the client to decide when to
    -- request diagnostics. VS Code can limit pulls to saves; Neovim currently
    -- pulls on change, so `onSave` leaves diagnostics stale.
    run = "onType",
  },
})

local function is_node_workspace_root(root)
  if not root then
    return false
  end

  local package_json = root .. "/package.json"
  if vim.fn.filereadable(package_json) ~= 1 then
    return false
  end

  local ok, package = pcall(vim.json.decode, table.concat(vim.fn.readfile(package_json), "\n"))
  return ok and type(package) == "table" and package.workspaces ~= nil
end

vim.lsp.config("ts7", {
  settings = {
    typescript = {
      inlayHints = {
        parameterNames = {
          enabled = "none",
          suppressWhenArgumentMatchesName = true,
        },
        parameterTypes = { enabled = false },
        variableTypes = { enabled = false },
        propertyDeclarationTypes = { enabled = false },
        functionLikeReturnTypes = { enabled = false },
        enumMemberValues = { enabled = false },
      },
    },
  },
  cmd = function(dispatchers, config)
    local cmd = "tsc"
    local local_cmd = (config or {}).root_dir and config.root_dir .. "/node_modules/.bin/tsc"
    if local_cmd and vim.fn.executable(local_cmd) == 1 then
      cmd = local_cmd
    end
    return vim.lsp.rpc.start({ cmd, "--lsp", "--stdio" }, dispatchers)
  end,
  filetypes = {
    "javascript",
    "javascriptreact",
    "typescript",
    "typescriptreact",
  },
  root_dir = function(bufnr, on_dir)
    local deno_root = vim.fs.root(bufnr, { "deno.json", "deno.jsonc" })
    local deno_lock_root = vim.fs.root(bufnr, { "deno.lock" })
    local git_root = vim.fs.root(bufnr, { ".git" })
    local node_package_root = vim.fs.root(
      bufnr,
      { "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "bun.lock" }
    )
    local project_root = (is_node_workspace_root(git_root) and git_root)
      or node_package_root
      or git_root

    if deno_lock_root and (not project_root or #deno_lock_root > #project_root) then
      return
    end
    if deno_root and (not project_root or #deno_root >= #project_root) then
      return
    end

    on_dir(project_root or vim.fn.getcwd())
  end,
})

vim.lsp.config("tsrs", {
  settings = vim.lsp.config.ts7.settings,
  filetypes = vim.lsp.config.ts7.filetypes,
  root_dir = vim.lsp.config.ts7.root_dir,
  cmd = function(dispatchers, config)
    local cmd = "tsrs"
    local local_cmd = (config or {}).root_dir and config.root_dir .. "/node_modules/.bin/tsrs"
    if local_cmd and vim.fn.executable(local_cmd) == 1 then
      cmd = local_cmd
    end
    return vim.lsp.rpc.start({ cmd, "--lsp", "--stdio" }, dispatchers)
  end,
})

-- Hover docs from denols use markdown code fences tagged `ts`.
vim.g.markdown_fenced_languages = { "ts=typescript" }

vim.lsp.config("denols", {
  settings = {
    deno = {
      enable = true,
    },
  },
})

vim.lsp.enable({ "jsonls" })
