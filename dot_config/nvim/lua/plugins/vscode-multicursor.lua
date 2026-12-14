if not vim.g.vscode then return {} end

local api = vim.api
local ns = api.nvim_create_namespace "vscode_mc_pending" -- cursors placed with Q ("pending cursors")
local last = {} -- cursor positions from the previous run, used by gQ

local function vscode() return require "vscode" end

-- nvim uses byte columns, VS Code uses UTF-16 columns (they differ for CJK, emoji)
local function u16(buf, row, bytecol)
  local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
  return vim.str_utfindex(line, "utf-16", math.min(bytecol, #line), false)
end

-- { start line, start col, end line, end col }, all 0-based
local function sel(buf, row, scol, ecol) return { row, u16(buf, row, scol), row, u16(buf, row, ecol or scol) } end

-- Set multiple selections/cursors in VS Code. The first one is the primary cursor.
local SET_JS = [[
  const ed = vscode.window.activeTextEditor
  if (!ed) return 0
  const list = args.sels.map(s => new vscode.Selection(s[0], s[1], s[2], s[3]))
  if (args.keep_primary) list.unshift(ed.selection)
  const seen = new Set()
  const uniq = list.filter(s => {
    const k = [s.anchor.line, s.anchor.character, s.active.line, s.active.character].join(':')
    if (seen.has(k)) return false
    seen.add(k)
    return true
  })
  ed.selections = uniq
  ed.revealRange(uniq[0])
  return uniq.length
]]

local function set_selections(sels, keep_primary)
  if #sels == 0 then return end
  vscode().eval_async(SET_JS, { args = { sels = sels, keep_primary = keep_primary == true } })
end

local function status(msg) vscode().eval_async("vscode.window.setStatusBarMessage(args, 2000)", { args = msg }) end

local function clear_pending(buf) api.nvim_buf_clear_namespace(buf or 0, ns, 0, -1) end

local function pending(buf) return api.nvim_buf_get_extmarks(buf or 0, ns, 0, -1, {}) end

-- Enter Insert mode and put the VS Code cursors at sels (sels[1] is the primary cursor)
local function insert_with(sels)
  if #sels == 0 then return end
  clear_pending(0)
  last = sels
  vscode().with_insert(function() set_selections(sels, false) end)
end

-- Q: add/remove a cursor at the current position. 1Q always adds, 2Q always removes (same as nvim 0.13)
local function toggle_cursor()
  local force = vim.v.count -- 0 = toggle, 1 = add, 2 = remove
  local row, col = unpack(api.nvim_win_get_cursor(0))
  row = row - 1
  local hit = api.nvim_buf_get_extmarks(0, ns, { row, col }, { row, col }, {})
  if #hit > 0 and force ~= 1 then
    api.nvim_buf_del_extmark(0, ns, hit[1][1])
  elseif #hit == 0 and force ~= 2 then
    local opts = {}
    if col < #api.nvim_get_current_line() then opts = { end_col = col + 1, hl_group = "Visual" } end
    api.nvim_buf_set_extmark(0, ns, row, col, opts)
  end
  status(("Multicursor: %d pending (press i to start typing, Ctrl+L to clear)"):format(#pending(0)))
end

-- After placing cursors with Q, pressing i (or any other key that enters Insert) hands them to VS Code
local function on_insert_enter(ev)
  if #pending(ev.buf) == 0 then return end
  vim.defer_fn(function()
    if not api.nvim_buf_is_valid(ev.buf) then return end
    local sels = {}
    for _, m in ipairs(pending(ev.buf)) do
      sels[#sels + 1] = sel(ev.buf, m[2], m[3])
    end
    clear_pending(ev.buf)
    local r, c = unpack(api.nvim_win_get_cursor(0))
    last = { sel(ev.buf, r - 1, c), unpack(sels) }
    set_selections(sels, true) -- keep VS Code's current primary cursor
  end, 50) -- if vscode-neovim overrides the cursors, increase 50
end

-- {Visual}Q: put a cursor on every selected line, at the column of the cursor
local function visual_cursors()
  local l1, cur = vim.fn.line "v", vim.fn.line "."
  local col = vim.fn.col "." - 1
  local sels = { sel(0, cur - 1, col) }
  for l = math.min(l1, cur), math.max(l1, cur) do
    if l ~= cur then sels[#sels + 1] = sel(0, l - 1, col) end
  end
  insert_with(sels)
end

-- zq* / zq#: all occurrences of the word under the cursor -> VS Code's native changeAll (Ctrl+F2)
local function change_all()
  clear_pending(0)
  vscode().with_insert(function() vscode().action "editor.action.changeAll" end)
end

-- zqn / zqN / zqgn: select every match of the last search (@/)
local function all_search_matches()
  local pat = vim.fn.getreg "/"
  if pat == "" then return vscode().notify "No previous search" end
  local ok, ms = pcall(vim.fn.matchbufline, "%", pat, 1, "$")
  if not ok or #ms == 0 then return vscode().notify("No matches found: " .. pat) end
  local r, c = unpack(api.nvim_win_get_cursor(0))
  r = r - 1
  local first = 1 -- primary cursor: the first match after the cursor position
  for i, m in ipairs(ms) do
    if m.lnum - 1 > r or (m.lnum - 1 == r and m.byteidx >= c) then
      first = i
      break
    end
  end
  local sels = {}
  for k = 0, #ms - 1 do
    local m = ms[(first - 1 + k) % #ms + 1]
    sels[#sels + 1] = sel(0, m.lnum - 1, m.byteidx, m.byteidx + #m.text)
  end
  insert_with(sels)
end

-- ]C / [C: jump between the pending cursors placed with Q
local function jump(forward)
  local marks = pending(0)
  if #marks == 0 then return end
  local r, c = unpack(api.nvim_win_get_cursor(0))
  r = r - 1
  for _ = 1, vim.v.count1 do
    local target
    if forward then
      for _, m in ipairs(marks) do
        if m[2] > r or (m[2] == r and m[3] > c) then
          target = m
          break
        end
      end
      target = target or marks[1]
    else
      for i = #marks, 1, -1 do
        local m = marks[i]
        if m[2] < r or (m[2] == r and m[3] < c) then
          target = m
          break
        end
      end
      target = target or marks[#marks]
    end
    r, c = target[2], target[3]
  end
  api.nvim_win_set_cursor(0, { r + 1, c })
end

-- Run the original mapping (AstroCore format: string, function, or { rhs, desc = ... })
local function run_original(orig)
  local rhs = type(orig) == "table" and orig[1] or orig
  if type(rhs) == "function" then
    rhs()
  elseif type(rhs) == "string" then
    api.nvim_feedkeys(vim.keycode(rhs), "m", false)
  end
end

---@type LazySpec
return {
  "AstroNvim/astrocore",
  ---@param opts AstroCoreOpts
  opts = function(_, opts)
    local maps = opts.mappings or {}
    opts.mappings = maps
    maps.n = maps.n or {}
    maps.x = maps.x or {}

    maps.n["Q"] = { toggle_cursor, desc = "Toggle cursor here (VS Code multicursor)" }
    maps.x["Q"] = { visual_cursors, desc = "Cursor on each selected line (VS Code multicursor)" }

    maps.n["zq*"] = { change_all, desc = "Cursors at all occurrences of word" }
    maps.n["zq#"] = { change_all, desc = "Cursors at all occurrences of word" }
    for _, lhs in ipairs { "zqn", "zqN", "zqgn" } do
      maps.n[lhs] = { all_search_matches, desc = "Cursors at all search matches" }
    end
    -- Other zq{motion} have no VS Code equivalent; block them so the built-in versions (which error) don't run
    local zq_unsupported = {
      function() vscode().notify "Only zq* / zq# / zqn / zqN / zqgn are supported in VS Code" end,
      desc = "Multicursor: unsupported zq in VS Code",
    }
    maps.n["zq"] = zq_unsupported
    maps.x["zq"] = zq_unsupported

    maps.n["]C"] = { function() jump(true) end, desc = "Next cursor" }
    maps.n["[C"] = { function() jump(false) end, desc = "Previous cursor" }

    maps.n["gQ"] = {
      function()
        if #last == 0 then return vscode().notify "No previous multicursor" end
        insert_with(last)
      end,
      desc = "Restore last cursors",
    }

    -- Ctrl+L: AstroNvim and the vscode recipe both use it to "move to the right window".
    -- With pending cursors, clear them first (same as nvim 0.13); otherwise fall back to the original mapping.
    local orig_ctrl_l = maps.n["<C-L>"]
    maps.n["<C-L>"] = {
      function()
        if #pending(0) > 0 then
          clear_pending(0)
          vim.cmd.nohlsearch()
        else
          run_original(orig_ctrl_l)
        end
      end,
      desc = "Clear cursors, or move to right split",
    }

    -- Ctrl+Backspace: the key AstroNvim 7 uses to clear multicursors; here it clears the pending cursors.
    -- VS Code doesn't send Ctrl+Backspace to nvim by default; add a passthrough in keybindings.json (see README).
    maps.n["<C-BS>"] = {
      function() clear_pending(0) end,
      desc = "Clear Multicursors",
    }

    maps.n["q="] = {
      function() vscode().notify "VS Code multicursors already move together; q= is not needed" end,
      desc = "Multicursor follow mode (not needed in VS Code)",
    }

    -- (Optional) the official vscode-neovim README approach: Ctrl+D selects the next occurrence
    -- for _, mode in ipairs { "n", "x", "i" } do
    --   maps[mode] = maps[mode] or {}
    --   maps[mode]["<C-D>"] = {
    --     function()
    --       vscode().with_insert(function() vscode().action "editor.action.addSelectionToNextFindMatch" end)
    --     end,
    --     desc = "Add selection to next match",
    --   }
    -- end

    opts.autocmds = opts.autocmds or {}
    opts.autocmds.vscode_multicursor = {
      { event = "InsertEnter", desc = "Hand pending cursors to VS Code", callback = on_insert_enter },
    }
  end,
}
