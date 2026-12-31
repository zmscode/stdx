// The sidebar and the theme picker, on the pages that Zig makes. It follows
// ~/Projects/zig-patterns/theme/app.js. Zig's own script fills the page.
"use strict";

const root = document.documentElement;

function el(tag, props, ...children) {
	const node = Object.assign(document.createElement(tag), props);
	node.append(...children);
	return node;
}

// Cookies are per host, so the theme carries over to zig-docs on its own port.
function savedTheme() {
	return (document.cookie.match(/(?:^|; )theme=([\w-]+)/) || [])[1] || "0x96f";
}

// The names and texts of the files in a tar archive.
function* tarFiles(bytes) {
	const decoder = new TextDecoder();
	const text = (start, length) =>
		decoder.decode(bytes.subarray(start, start + length)).split("\0")[0];
	for (let at = 0; at + 512 <= bytes.length && bytes[at] !== 0;) {
		const size = parseInt(text(at + 124, 12), 8) || 0;
		const prefix = text(at + 345, 155);
		const name = (prefix ? prefix + "/" : "") + text(at, 100);
		yield { name, source: () => text(at + 512, size) };
		at += 512 + Math.ceil(size / 512) * 512;
	}
}

// The public modules of the package: each `pub const x = @import` in its root file.
async function modules() {
	const bytes = new Uint8Array(await (await fetch("/sources.tar")).arrayBuffer());
	const found = [];
	for (const file of tarFiles(bytes)) {
		const [package_, base, ...rest] = file.name.split("/");
		if (package_ === "std" || rest.length > 0 || !base) continue;
		for (const [, name] of file
			.source()
			.matchAll(/^pub const (\w+) = @import\("[^"]+\.zig"\)/gm)) {
			found.push({ name, href: `#${package_}.${name}` });
		}
	}
	return found.sort((a, b) => a.name.localeCompare(b.name));
}

// What Zig's own code knows about a declaration. Its script loads the program
// that answers, so these work only after the first page shows.
const zig = () => window.wasm.instance.exports;

function zigText(packed) {
	const bytes = new Uint8Array(zig().memory.buffer, Number(packed & 0xffffffffn), Number(packed >> 32n));
	return new TextDecoder().decode(bytes);
}

// The index of a declaration, through each `const a = b`, and its category.
function resolve(path) {
	const bytes = new TextEncoder().encode(path);
	const at = zig().set_input_string(bytes.length);
	new Uint8Array(zig().memory.buffer, at, bytes.length).set(bytes);
	let index = zig().find_decl();
	if (index === -1) return null;
	let category = zig().categorize_decl(index, 0);
	for (let hops = 0; category === 7 && hops < 8; hops++) {
		index = zig().get_aliasee();
		category = zig().categorize_decl(index, 0);
	}
	return { index, category };
}

// The first sentence of a doc comment.
function summaryOf(index) {
	const page = new DOMParser().parseFromString(zigText(zig().decl_docs_html(index, true)), "text/html");
	const text = page.body.textContent.trim().replace(/\s+/g, " ");
	return text.split(/(?<=\.) /)[0];
}

// The groups of a module in the sidebar, by the category numbers of Zig.
const GROUPS = [
	["Functions", [3]],
	["Types", [0, 1, 5, 8, 9, 10]],
	["Constants", [2, 4, 6]],
];

function membersOf({ index, category }) {
	// A type function keeps its members in the type that it returns.
	const packed = category === 10 ? zig().type_fn_members(index, false) : zig().namespace_members(index, false);
	const list = new Uint32Array(zig().memory.buffer, Number(packed & 0xffffffffn), Number(packed >> 32n)).slice();
	return Array.from(list, (member) => {
		const name = zigText(zig().decl_name(member));
		const path = zigText(zig().decl_fqn(member));
		return { name, path, found: resolve(path) };
	})
		.filter((member) => member.found)
		.sort((a, b) => a.name.localeCompare(b.name));
}

// Zig names a declaration by its file, such as `stdx.math.math.bisect`. These are
// the file names of the modules, and the names that a program uses for them.
const publicNames = new Map();

function publicName(name) {
	for (const [file, module] of publicNames) {
		if (name === file || name.startsWith(file + ".")) return module + name.slice(file.length);
	}
	return name;
}

function memberGroups(members, module) {
	return GROUPS.flatMap(([title, categories]) => {
		const items = members.filter((member) => categories.includes(member.found.category));
		if (items.length === 0) return [];
		const rows = items.map((member) => {
			const link = el("a", { href: `#${module}.${member.name}`, textContent: member.name });
			link.dataset.decl = member.found.index;
			link.title = summaryOf(member.found.index);
			return el("li", {}, link);
		});
		const heading = el("summary", { textContent: `${title} (${items.length})` });
		return [el("details", { className: "group" }, heading, el("ul", {}, ...rows))];
	});
}

// One module: its name, what it is for, and its declarations when open.
function moduleItem({ name, href }) {
	const found = resolve(href.slice(1));
	const link = el("a", { href, textContent: name });
	const about = el("span", { className: "about", textContent: found ? summaryOf(found.index) : "" });
	const item = el("details", { className: "module" }, el("summary", {}, link, about));
	if (found) {
		publicNames.set(zigText(zig().decl_fqn(found.index)), href.slice(1));
		item.append(...memberGroups(membersOf(found), href.slice(1)));
	}
	return el("li", {}, item);
}

// Marks the page in the sidebar, and opens its module.
function markActive(list) {
	const page = publicName(location.hash.slice(1).split("?")[0]);
	const declared = page && !page.startsWith("src/") ? String(resolve(page)?.index) : null;
	for (const link of list.querySelectorAll("a")) {
		const href = link.getAttribute("href");
		const inside = "#" + page === href || ("#" + page).startsWith(href + ".");
		const isModule = link.parentElement.tagName === "SUMMARY";
		const here = isModule ? inside : link.dataset.decl === declared;
		link.classList.toggle("active", here);
		if (isModule && inside) link.closest("details").open = true;
		// A group stays closed, unless the page is one of its names.
		if (!isModule && here) link.closest("details.group").open = true;
	}
}

// The source below a page is long, so it starts closed. The source view is open.
function foldSource() {
	const source = document.getElementById("sectSource");
	const title = source.querySelector("h2");
	const set = (open) => {
		source.classList.toggle("open", open);
		title.setAttribute("aria-expanded", String(open));
	};
	title.tabIndex = 0;
	title.setAttribute("role", "button");
	title.addEventListener("click", () => set(!source.classList.contains("open")));
	title.addEventListener("keydown", (event) => {
		if (event.key === "Enter" || event.key === " ") title.click();
	});
	const reset = () => set(location.hash.startsWith("#src/"));
	addEventListener("hashchange", reset);
	reset();
}


// Zig's heading gives only the kind, such as "struct". Show the full name in its
// place. The address has that name, except on the first page and in a source view.
function nameHeading(heading) {
	const address = location.hash.slice(1).split("?")[0];
	if (!address || address.startsWith("src/")) return;
	const name = publicName(address);
	if (heading.textContent !== name) heading.textContent = name;
}

// Zig colours the signatures and the source view, but not the code in a doc
// comment. This does that, as ~/Projects/zig-docs/theme/highlight.js does.
const KEYWORDS = new Set(
	(
		"addrspace align allowzero and anyframe anytype asm break callconv catch comptime const " +
		"continue defer else enum errdefer error export extern fn for if inline linksection " +
		"noalias noinline nosuspend opaque or orelse packed pub resume return struct suspend " +
		"switch test threadlocal try union unreachable var volatile while"
	).split(" "),
);
const TYPES =
	/^([iu]\d+|f16|f32|f64|f128|usize|isize|bool|void|type|noreturn|anyerror|comptime_int|[A-Z]\w*[a-z]\w*)$/;
const TOKEN =
	/(\/\/[^\n]*)|("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|(\b\d[\w.]*\b)|(\berror\.\w+)|(@?[A-Za-z_]\w*)/g;

function tokenKind([, comment, string, number, error, word], next, previous) {
	if (comment) return "comment";
	if (string) return "str";
	if (number) return "number";
	if (error) return "err";
	if (word.startsWith("@")) return "builtin";
	if (KEYWORDS.has(word)) return "kw";
	if (/^(null|true|false|undefined)$/.test(word)) return "null";
	if (TYPES.test(word)) return "type";
	if (next === "(") return "fn";
	return previous === "." ? "member" : "";
}

function highlight(block) {
	const code = block.textContent;
	const out = document.createDocumentFragment();
	let last = 0;
	for (const match of code.matchAll(TOKEN)) {
		const end = match.index + match[0].length;
		const kind = tokenKind(match, code[end], code[match.index - 1]);
		if (!kind) continue;
		const span = el("span", { className: `tok-${kind}`, textContent: match[0] });
		out.append(code.slice(last, match.index), span);
		last = end;
	}
	out.append(code.slice(last));
	block.replaceChildren(out);
}

// Code with no colour has no child elements. A link or a coloured block has some.
// Inline code gets colour too. A `bash` block is not Zig.
function highlightDocs() {
	const areas = "#tldDocs, .fieldDocs, #listFns, #listFnErrors, #listParams, #listFields";
	for (const code of document.querySelectorAll(`:is(${areas}) code`)) {
		if (done.has(code) || code.firstElementChild || /language-(?!zig)/.test(code.className))
			continue;
		done.add(code);
		highlight(code);
	}
}
// A block with no token stays plain text, so remember it, or the observer loops.
const done = new WeakSet();

function themePicker() {
	const picker = el(
		"select",
		{ id: "themePicker", ariaLabel: "Theme" },
		el("option", { value: "0x96f", textContent: "0x96f" }),
		el("option", { value: "gruvbox", textContent: "Gruvbox Dark" }),
	);
	picker.value = root.dataset.theme;
	picker.addEventListener("change", () => {
		root.dataset.theme = picker.value;
		document.cookie = `theme=${picker.value}; path=/; max-age=31536000; SameSite=Lax`;
	});
	return picker;
}

function gripBar() {
	const grip = el("div", { id: "grip", title: "Drag to resize" });
	grip.addEventListener("pointerdown", (down) => {
		grip.setPointerCapture(down.pointerId);
		const move = (event) =>
			root.style.setProperty("--side", `${Math.max(180, event.clientX)}px`);
		grip.addEventListener("pointermove", move);
		grip.addEventListener("pointerup", () => grip.removeEventListener("pointermove", move), {
			once: true,
		});
	});
	return grip;
}

// The Back and Forward of the browser, for a window that does not show them. A
// button is off only where the browser can tell that there is no page.
function arrows() {
	const back = el("button", { textContent: "←", title: "Back", ariaLabel: "Back" });
	const forward = el("button", { textContent: "→", title: "Forward", ariaLabel: "Forward" });
	back.addEventListener("click", () => history.back());
	forward.addEventListener("click", () => history.forward());
	const update = () => {
		back.disabled = window.navigation?.canGoBack === false;
		forward.disabled = window.navigation?.canGoForward === false;
	};
	window.navigation?.addEventListener("currententrychange", update);
	addEventListener("pageshow", update);
	update();
	return el("div", { id: "arrows" }, back, forward);
}

root.dataset.theme = savedTheme();
const list = el("ul", {});
const sidebar = el(
	"div",
	{ id: "sidebar" },
	el(
		"header",
		{},
		el("a", { className: "home", href: "#", textContent: "API docs" }),
		themePicker(),
	),
	document.getElementById("search"),
	el("details", { open: true }, el("summary", { textContent: "Modules" }), list),
);
document.body.prepend(sidebar, gripBar());
document.getElementById("navWrap").prepend(arrows());
new MutationObserver(highlightDocs).observe(document.querySelector("section"), {
	childList: true,
	subtree: true,
});
const heading = document.querySelector("#hdrName > span");
// Zig writes the heading again after each change of page.
new MutationObserver(() => nameHeading(heading)).observe(heading, {
	childList: true,
	characterData: true,
	subtree: true,
});
addEventListener("hashchange", () => markActive(list));
foldSource();

// Zig hides its "Loading" line when it has read the source.
const shown = new Promise((done) => {
	const status = document.getElementById("status");
	const check = () => (status.classList.contains("hidden") ? done() : setTimeout(check, 100));
	check();
});
Promise.all([modules(), shown]).then(([found]) => {
	list.append(...found.map(moduleItem));
	markActive(list);
	nameHeading(document.querySelector("#hdrName > span"));
});
