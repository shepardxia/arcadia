// Pull requests from a company's own GitHub (#1591), read off the pulls page a signed-in browser gets: GitHub Enterprise
// Server 3.20 answers 406 to the JSON requests the github.com folder makes.
//
// How to read that page is adapted from https://github.com/asahasrabuddhe/cra-github-enterprise-live-folder:
// Copyright (c) 2026 Ajitem Sahasrabuddhe. MIT License, resources/licenses/github-enterprise-live-folder.txt.
const PAGE_SIZE = 25, MAX_PAGES = 4;
const queries = {authored: "author:@me", review: "user-review-requested:@me", teamReview: "review-requested:@me"};
const presentation = {
    folderTitle: "Pull Requests", menuTitle: "Pull Requests", icon: "icon.svg",
    filters: [
        {id: "authored", title: "Created by Me", enabledByDefault: true},
        {id: "review", title: "Review Requests", enabledByDefault: true},
        {id: "teamReview", title: "Team Review Requests", enabledByDefault: true}
    ],
    groups: {title: "Repositories", description: "This list is generated based on your currently active pull requests."},
    setup: {
        key: "server",
        title: "Add a GitHub Enterprise Live Folder",
        message: "Enter the address you open GitHub Enterprise at. The folder signs in with this Space’s Profile.",
        placeholder: "https://github.example.com",
        defaultValue: "",
        invalidTitle: "That isn’t a GitHub Enterprise address",
        invalidMessage: "Use the address you open GitHub Enterprise at, like https://github.example.com."
    },
    statusMessages: {
        notSignedIn: "Not signed in to GitHub Enterprise", rateLimited: "GitHub Enterprise rate limit exceeded",
        unexpectedPage: "Failed to update: unexpected GitHub Enterprise response",
        network: "Failed to update: GitHub Enterprise can’t be reached"
    }
};

function fail(code) { throw new Error(code); }
// The address is kept as it was typed, page and all; GitHub always sits at the server's root.
function serverOf(input) { return /^https?:\/\/[^/?#]+/.exec(input.settings.server ?? "")?.[0] ?? fail("unexpectedPage"); }
function entities(text) {
    const names = {lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", amp: "&"};
    return text.replace(/&(?:(lt|gt|quot|apos|nbsp|amp)|#(\d+)|#x([0-9a-f]+));/gi, (original, name, decimal, hex) => {
        if (name) return names[name.toLowerCase()];
        const value = decimal ? parseInt(decimal, 10) : parseInt(hex, 16);
        return value > 0 && value <= 0x10ffff && !(value >= 0xd800 && value <= 0xdfff) ? String.fromCodePoint(value) : original;
    });
}
function plain(html) { return entities(html.replace(/<[^>]*>/g, "")).replace(/\s+/g, " ").trim(); }
function attribute(name, tag) { return new RegExp('(?:^|\\s)' + name + '="([^"]*)"').exec(tag)?.[1] ?? null; }
function links(html) { return [...html.matchAll(/<a\b([^>]*)>([\s\S]*?)<\/a>/g)].map(m => ({tag: m[1], html: m[2]})); }
function seconds(text) { const value = Date.parse(text ?? "") / 1000; return Number.isFinite(value) ? value : null; }
function repositoryOf(link, server) {
    const path = link.startsWith(server + "/") ? link.slice(server.length) : link;
    return /^\/([\w.-]+\/[\w.-]+)\/pull\/\d+$/.exec(path)?.[1] ?? null;
}

function read(url, server) {
    const response = cra.session.fetch(url, {headers: {Accept: "text/html"}});
    if (response.status === 0) fail("network");
    if (response.status === 401) fail("notSignedIn");
    if (response.status === 429 || (response.status === 403 && /rate limit/i.test(response.body))) fail("rateLimited");
    const path = response.url.startsWith(server + "/") ? response.url.slice(server.length).split(/[?#]/)[0] : null;
    if (path === null || path === "/login" || path.startsWith("/session") || path.endsWith("/sso")) fail("notSignedIn");
    if (response.status < 200 || response.status >= 300 || path !== "/pulls") fail("unexpectedPage");
    const viewer = /<meta\b[^>]*\bname="user-login"[^>]*>/.exec(response.body)?.[0];
    if (!viewer) fail("unexpectedPage");
    if (!attribute("content", viewer)) fail("notSignedIn");
    return response.body;
}

// "10 Open" above the list, null on a page without it. An empty list says "0 Open".
function openCount(html) {
    const start = html.indexOf("table-list-header-toggle");
    if (start < 0) return null;
    const selected = links(html.slice(start)).find(link => (attribute("class", link.tag) ?? "").split(/\s+/).includes("selected"));
    const count = /^(\d[\d,]*) Open$/.exec(selected ? plain(selected.html) : "")?.[1];
    return count ? Number(count.replace(/,/g, "")) : null;
}

// A row's pull request, or null for one that merged or closed since the server last indexed it (#523).
function parseRow(html, server) {
    if (/<svg\b[^>]*\bocticon-git-(?:merge|pull-request-closed)(?![\w-])/.test(html)) return null;
    for (const link of links(html)) {
        if (attribute("data-hovercard-type", link.tag) !== "pull_request") continue;
        const group = repositoryOf(attribute("href", link.tag) ?? "", server), title = plain(link.html);
        if (!group || !title) continue;
        const url = server + "/" + group + "/pull/" + /\d+$/.exec(attribute("href", link.tag))[0];
        const start = html.indexOf('class="opened-by"'), opened = start < 0 ? "" : html.slice(start);
        const author = links(opened)[0];
        return {id: url, url, title, subtitle: author ? plain(author.html) || null : null, group,
            createdAt: seconds(/<relative-time\b[^>]*\bdatetime="([^"]+)"/.exec(opened)?.[1])};
    }
    return fail("unexpectedPage");
}
function rowsOf(html) {
    const starts = [...html.matchAll(/<div\b[^>]*\bclass="[^"]*\bjs-issue-row\b[^"]*"[^>]*>/g)].map(m => m.index);
    return starts.map((start, i) => html.slice(start, starts[i + 1]));
}

// The newer dashboard, github.com's own, has its list as JSON inside the page. Null on a page without it.
function dashboard(html, server) {
    for (const m of html.matchAll(/<script\b[^>]*type="application\/json"[^>]*>([\s\S]*?)<\/script>/g)) {
        if (!m[1].includes('"pullsDashboardSurfaceContentRoute"')) continue;
        let results;
        try { results = JSON.parse(m[1]).payload?.pullsDashboardSurfaceContentRoute?.results; } catch (_) { continue; }
        if (!Array.isArray(results)) continue;
        return results.filter(row => !["MERGED", "CLOSED"].includes(row?.state) && !row?.mergedAt && !row?.closedAt).map(row => {
            const url = typeof row?.permalink === "string" ? row.permalink : "", group = url.startsWith(server + "/") ? repositoryOf(url, server) : null;
            if (!group || typeof row.title !== "string") fail("unexpectedPage");
            return {id: url, url, title: plain(row.title), subtitle: row.author?.displayLogin ?? null, group, createdAt: seconds(row.createdAt)};
        });
    }
    return null;
}

function search(server, filter) {
    const url = server + "/pulls?q=" + encodeURIComponent("is:pr is:open archived:false " + queries[filter] + " sort:updated-desc");
    const items = [];
    for (let page = 1; page <= MAX_PAGES; page++) {
        const html = read(page === 1 ? url : url + "&page=" + page, server);
        const rows = rowsOf(html), count = openCount(html);
        if (!rows.length) {
            const newer = page === 1 ? dashboard(html, server) : null;
            if (newer) return newer;
            // Nothing readable, and the page doesn't say the list ends here.
            if (count === null || count > (page - 1) * PAGE_SIZE) fail("unexpectedPage");
        }
        items.push(...rows.map(row => parseRow(row, server)).filter(Boolean));
        if (count === null ? rows.length < PAGE_SIZE : count <= page * PAGE_SIZE) break;
    }
    return items;
}

function refresh(input) {
    const server = serverOf(input), items = new Map();
    for (const {id} of presentation.filters) {
        if (!input.filters.includes(id)) continue;
        for (const item of search(server, id)) if (!items.has(item.url)) items.set(item.url, item);
    }
    return {items: [...items.values()].sort((a, b) => (b.createdAt ?? 0) - (a.createdAt ?? 0)), actions: [], preservedGroups: []};
}

return {
    describe() { return presentation; }, refresh,
    signIn(input) {
        const server = serverOf(input), host = server.replace(/^https?:\/\//, "");
        return {title: "Sign In to GitHub Enterprise…", url: server + "/login?return_to=%2Fpulls",
            warning: "Sign back in to GitHub Enterprise.",
            emptyText: "Pull requests from you and your team will show up here automatically",
            failureText: "We’re having trouble connecting to GitHub Enterprise; click here to see your Pull Requests.",
            failureURL: server + "/pulls", instanceLabel: "GitHub Enterprise (" + host + ")", detailLabel: host};
    },
    pageChanged(input) {
        const server = serverOf(input), url = input.url ?? "", previous = input.previousURL ?? "";
        const group = url.startsWith(server + "/") ? repositoryOf(url.split(/[?#]/)[0], server) : null;
        const created = group && previous.startsWith(server + "/" + group + "/compare");
        const reviewed = group && url.includes("#pullrequestreview-") && !previous.includes("#pullrequestreview-");
        return {state: input.state ?? {}, refreshAfter: created || reviewed ? [5, 45] : [], checkSignIn: url.startsWith(server + "/")};
    }
};
