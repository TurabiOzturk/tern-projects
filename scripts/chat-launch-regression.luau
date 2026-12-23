--!strict
-- `sources` is supplied by test_chat_launch.py; load production modules unchanged.
local function fixture()
	local f: any = {now = 100, pending = {}, claims = {}, links = {}, tabs = 0, splits = {}, closed = {}, files = {}, agents = {}, focused = 42, hooks = {}}
	local updates = {tern_executable = function() return "tern" end}
	local fake: any = {
		ui = {}, runtime = {os = "macos"},
		json = {null = {}, decode = function(value) return value end},
		pane = {list = function() return {{pane = 42}} end},
		kv = {get = function(key) return f.claims[key] end, set = function(key, value) f.claims[key] = value end},
		now = function() return f.now * 1000 end,
		getenv = function(name) return if name == "HOME" then "/home/test" else nil end,
		timer = function() return {cancel = function() end} end,
		on = function(name, handler) f.hooks[name] = handler end, command = function() end,
		fs = {exists = function(path) return f.files[path] ~= nil end, read = function(path) return f.files[path] end},
		log = {error = function(message) error(message) end},
		process = {run = function(argv, opts, cb) table.insert(f.pending, {argv = argv, opts = opts, cb = cb}) end},
		route = {link = function(handler) f.route = handler end},
	}
	local cache = {}
	local function load(name)
		if cache[name] then return cache[name] end
		local source = sources[name]
		local chunk = assert(loadstring(source, name))
		local environment = setmetatable({tern = fake, os = {time = function() return f.now end}, require = function(path)
			if path == "./lib/i18n" or path == "../lib/i18n" or path == "./i18n" then return load("lib/i18n") end
			if path == "./lib/resume" or path == "./resume" then return load("lib/resume") end
			if path == "../lib/chat-launch" then return load("lib/chat-launch") end
			if path == "../lib/workspaces" then return load("lib/workspaces") end
			if path == "./lib/workspace-agents" then return load("lib/workspace-agents") end
			if path == "../lib/updates" or path == "./lib/updates" or path == "./updates" then return updates end
			if path == "./lib/fmt" or path == "../lib/fmt" then return {pct = function(v) return v end, unpct = function(v) return v end} end
			if path == "./lib/follow-cwd" then return load("lib/follow-cwd") end
			-- The window sidebar stays inert here.
			if path == "./lib/live-agents" then return {start = function() end} end
			if path == "./lib/sidebar" then return {start = function() end, toggle = function() end, show = function() end, hide = function() end} end
			return {}
		end}, {__index = getfenv()})
		setfenv(chunk, environment)
		cache[name] = chunk()
		return cache[name]
	end
	local cx: any = {
		pane = 42, render = function() end, toast = function() end,
		open = function(_, url) table.insert(f.links, url) end,
		session = {
			panes = function() return f.panes or {{pane = 42, block = "tern-projects.panel", tab = 1}} end,
			focused = function() return f.focused end,
			event = function() end,
		},
		hosts = {current = function() return {kind = "local"} end},
		settings = {get = function() return f.agents end, keybinds = function() return {} end, bind = function() end},
		layout = {
			new_tab = function(_, opts) f.tabs += 1; f.tab_opts = opts; return 70 end,
			close = function(_, pane) table.insert(f.closed, pane) end,
			split = function(_, target, dir, opts)
				table.insert(f.splits, {target = target, dir = dir, opts = opts})
				return if f.layout_failure then nil else 80
			end,
		},
	}
	local panel = load("blocks/panel")
	load("window")
	f.state = {cx = cx, alive = true, workspaces = {available = false}}
	f.start = function()
		f.state.confirm = {kind = "launch", buttons = {}}
		f.state.pending_plan = {cwd = "/project", command = "codex"}
		panel.event(f.state, {ev = "action", act = "confirm", value = "launch-accept"}, cx)
	end
	f.start_terminal = function()
		f.state.confirm = {kind = "launch", buttons = {}}
		f.state.pending_plan = {cwd = "/project", command = ""}
		panel.event(f.state, {ev = "action", act = "confirm", value = "launch-accept"}, cx)
	end
	f.focus = function(pane)
		f.focused = pane
		f.hooks.focus({pane = pane}, cx)
	end
	f.choose_new = function(placement) fake.kv.set("new-chat-placement:v1", placement) end
	f.resume = function(action)
		f.state.rows = {chat = {kind = "session", ref = f.chat or {
			cwd = "/work", resume = {kind = "tab", command = 'codex resume "my session"'},
		}}}
		if action then panel.event(f.state, {ev = "action", act = action, value = "chat"}, cx)
		else panel.event(f.state, {ev = "activate", id = "main.rows", item = "chat"}, cx) end
	end
	f.argv = function() return assert(f.pending[1], "Expected pending CLI request").argv end
	f.reply = function(status, value)
		local request = table.remove(f.pending, 1)
		assert(request, "Expected a pending CLI request")
		request.cb({status = status, stdout = value, stderr = "", timed_out = status == -1})
	end
	f.receive = function()
		assert(#f.links == 1, "Expected one fallback link")
		f.route({url = f.links[1], pane = 42}, cx)
	end
	return f
end

local delayed = fixture()
delayed.start()
assert(next(delayed.claims) == nil, "Do not start fallback authorization while the CLI is still running")
delayed.now = 110
delayed.reply(-1, "")
local _, claim = next(delayed.claims)
assert(claim and claim.created == 110, "Fallback authorization must start after the full CLI timeout")
delayed.now = 119
delayed.receive()
assert(delayed.tabs == 1, "The fallback must still create a tab nine seconds after CLI failure")
delayed.receive()
assert(delayed.tabs == 1, "Consumed fallback authorization must reject replay")

local expired = fixture()
expired.start()
expired.now = 110
expired.reply(-1, "")
expired.now = 120
expired.receive()
assert(expired.tabs == 0, "Fallback authorization must expire ten seconds after CLI failure")

local successful = fixture()
successful.start()
successful.reply(0, {sessions = {{id = 7, tabs = {{blocks = {{id = 42}}}}}}})
assert(successful.argv()[2] == "new" and successful.argv()[3] == "tab", "New chat ignores the Resume preference")
successful.reply(0, {block = 70})
assert(#successful.links == 0, "Successful CLI launches must not send a fallback link")

local terminal = fixture()
terminal.start_terminal()
terminal.reply(0, {sessions = {{id = 7, tabs = {{blocks = {{id = 42}}}}}}})
local terminal_argv = terminal.argv()
assert(terminal_argv[2] == "new" and terminal_argv[3] == "tab" and not table.find(terminal_argv, "--"), "Terminal launch opens a tab without an explicit command")
terminal.reply(1, "")
terminal.receive()
assert(terminal.tabs == 1 and terminal.tab_opts.cwd == "/project" and terminal.tab_opts.command == nil, "Terminal fallback opens a default shell tab in the requested directory")

for _, direction in {"right", "down"} do
	local fresh = fixture()
	fresh.choose_new(direction)
	fresh.start()
	fresh.reply(0, {sessions = {{id = 7, tabs = {
		{blocks = {{id = 99, program = "shell"}}},
		{blocks = {{id = 42, program = "tern-projects.panel"}, {id = 9, program = "shell"}}},
	}}}})
	local argv = fresh.argv()
	assert(argv[2] == "split" and argv[3] == "7/9" and argv[4] == direction and argv[8] == "/project" and argv[11] == "codex", "New chat splits the work pane in the chosen direction without resume processing")
	fresh.choose_new("tab")
	fresh.panes = {{pane = 99, tab = 2}, {pane = 42, block = "tern-projects.panel", tab = 1}, {pane = 9, tab = 1}}
	fresh.reply(1, "")
	fresh.receive()
	assert(fresh.tabs == 0 and #fresh.splits == 1 and fresh.splits[1].target == 9 and fresh.splits[1].dir == direction, "Local fallback preserves the requested direction and origin tab")
end

local new_window = fixture()
new_window.choose_new("window")
new_window.start()
assert(#new_window.pending == 0, "New window must not launch from the session daemon")
new_window.focused = 99
new_window.receive()
assert(#new_window.pending == 0, "An unfocused Projects panel cannot open a new window")
new_window.focused = 42
new_window.receive()
local request = new_window.pending[1]
assert(#new_window.pending == 1 and request.argv[2] == "-e" and request.argv[3] == "codex" and request.opts.cwd == "/project", "The desktop window launches one Tern window running the chat in its project directory")
new_window.receive()
assert(#new_window.pending == 1 and new_window.tabs == 0 and #new_window.splits == 0, "New window must not open another pane or accept replay")

for _, direction in {"right", "down"} do
	local resumed = fixture()
	resumed.choose_new(direction)
	resumed.panes = {
		{pane = 42, block = "tern-projects.panel", kind = "plugin", tab = 1},
		{pane = 9, kind = "agent", tab = 1},
	}
	resumed.focus(9)
	resumed.focus(42)
	resumed.agents = {auto_acp = true}
	resumed.resume()
	assert(#resumed.pending == 0, "Normal Resume resolves the selected pane in its own window")
	resumed.receive()
	local split = resumed.splits[1]
	assert(resumed.tabs == 0 and #resumed.splits == 1 and split.target == 9 and split.dir == direction, "Resume honors the New chat split preference")
	assert(split.opts.cwd == "/work" and split.opts.command == 'tern acp codex --resume "my session"', "Resume preserves cwd and current ACP preferences")
	assert(#resumed.closed == 0, "Resume must not close an agent")
	resumed.receive()
	assert(#resumed.splits == 1, "Resume cannot replay a consumed claim")
end

local tabbed = fixture()
tabbed.choose_new("tab")
tabbed.resume()
tabbed.receive()
assert(tabbed.tabs == 1 and #tabbed.splits == 0, "Resume without an idle terminal honors New tab")

local resume_window = fixture()
resume_window.choose_new("window")
resume_window.agents = {auto_acp = true}
resume_window.resume()
assert(#resume_window.pending == 0, "Resume to a new window does not use the daemon")
resume_window.receive()
local desktop = resume_window.pending[1]
assert(#resume_window.pending == 1 and desktop.argv[2] == "-e" and desktop.argv[3] == 'tern acp codex --resume "my session"' and desktop.opts.cwd == "/work", "Resume to a new window preserves cwd and ACP")
resume_window.receive()
assert(#resume_window.pending == 1 and resume_window.tabs == 0 and #resume_window.splits == 0, "New window rejects replay")

for _, state in {
	{kind = "terminal", at_prompt = true, replace = true},
	{kind = "terminal", at_prompt = true, busy = true, replace = false},
	{kind = "terminal", at_prompt = true, running = {line = "build", ms = 1}, replace = false},
	{kind = "terminal", at_prompt = true, last = {line = "job &", status = 0}, replace = false},
	{kind = "agent", at_prompt = true, replace = false},
	{kind = "terminal", replace = false},
} do
	local current = fixture()
	current.choose_new("down")
	current.agents = {auto_acp = true}
	current.panes = {
		{pane = 42, block = "tern-projects.panel", kind = "plugin", tab = 1},
		{pane = 99, kind = "terminal", at_prompt = true, tab = 2},
		{pane = 9, kind = "agent", tab = 1},
		{pane = 10, kind = state.kind, at_prompt = state.at_prompt, busy = state.busy, running = state.running, last = state.last, tab = 1},
	}
	current.focus(10)
	current.focus(42)
	current.resume()
	assert(#current.pending == 0 and #current.links == 1, "Resume targets the selected work pane through its window")
	current.receive()
	local placed = current.splits[1]
	assert(current.tabs == 0 and #current.splits == 1 and placed.target == 10, "Resume uses the last selected split, never the first sibling or another tab")
	assert(placed.opts.cwd == "/work" and placed.opts.command == 'tern acp codex --resume "my session"', "Selected-pane Resume preserves cwd and ACP")
	assert(#current.closed == (if state.replace then 1 else 0), "Only a confirmed idle shell may be replaced")
	if state.replace then assert(current.closed[1] == 10, "Only the chosen idle shell closes")
	else assert(placed.dir == "down", "Occupied panes use the configured split direction") end
	current.receive()
	assert(#current.splits == 1, "Selected-pane Resume rejects replay")
end

local failed = fixture()
failed.panes = {
	{pane = 42, block = "tern-projects.panel", kind = "plugin", tab = 1},
	{pane = 10, kind = "terminal", at_prompt = true, tab = 1},
}
failed.layout_failure = true
failed.resume()
failed.receive()
assert(#failed.closed == 0, "An idle shell survives a failed replacement launch")

local unknown = fixture()
unknown.choose_new("right")
unknown.panes = {
	{pane = 42, block = "tern-projects.panel", kind = "plugin", tab = 1},
	{pane = 9, kind = "terminal", at_prompt = true, tab = 1},
	{pane = 10, kind = "terminal", at_prompt = true, tab = 1},
}
unknown.resume()
unknown.receive()
assert(#unknown.closed == 0 and unknown.tabs == 0 and #unknown.splits == 1, "Unknown focus never replaces an arbitrary idle shell")

local explicit = fixture()
explicit.choose_new("down")
explicit.panes = {
	{pane = 42, block = "tern-projects.panel", kind = "plugin", tab = 1},
	{pane = 10, kind = "terminal", at_prompt = true, tab = 1},
}
explicit.focus(10)
explicit.focus(42)
explicit.resume("resume-tab")
explicit.reply(0, {sessions = {{id = 7, tabs = {{blocks = {{id = 42}, {id = 10}}}}}}})
explicit.reply(0, "/config/plugins\n")
assert(explicit.argv()[2] == "new" and explicit.argv()[3] == "tab", "Open in new tab overrides Split down and bypasses idle-pane reuse")
explicit.reply(1, "")
explicit.receive()
assert(explicit.tabs == 1 and #explicit.closed == 0 and #explicit.splits == 0, "Explicit New tab keeps its destination even on CLI fallback")

local remote = fixture()
remote.choose_new("down")
remote.chat = {host = "remote", resume = {kind = "remote", ssh = "ssh -t server agent"}}
remote.resume()
remote.receive()
assert(remote.tabs == 0 and #remote.splits == 1 and remote.splits[1].dir == "down", "SSH Resume honors the same chat placement")

print("Chat launch regressions passed: shared placement, selected-pane safety, explicit New tab, SSH, authorization, expiry and replay")
