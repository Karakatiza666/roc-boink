//! The cookie jar of `credentials(Include)` (F12; docs/gpu/DESIGN.md 5.3, rule H6
//! `boink-credentials`): `Set-Cookie` of a response is kept and sent back by the RFC 6265
//! rules, in memory for the run. The Blitz host has the same rules in `hostio/jar.rs`, and
//! both run the case table `tests/dvui/net/cookie_cases.txt`.
//!
//! - A cookie is **host-only** (no `Domain`) or a **domain cookie**. A `Domain` is accepted only
//!   when the request host is that domain or a subdomain of it, and the domain is not
//!   single-label (`com`, `localhost`), not an IP address and not a public suffix (`co.uk`,
//!   `github.io`; hostlib/psl.zig); otherwise the whole cookie is refused. A public suffix
//!   that is the request host itself gives a host-only cookie, as in browsers.
//! - `Path` (the default path is the request path up to its last `/`) matches on a `/`
//!   boundary. `Secure` cookies are neither stored from nor sent over plain `http`.
//! - `Max-Age` wins over `Expires`; a cookie that is expired when it arrives deletes the cookie
//!   of its name, domain and path. `HttpOnly` and `SameSite` are ignored: app code never reads
//!   cookies, and a native app has no site to be same-site with.
//! - At most `max_cookies`; the oldest go first. Cookies are sent longest path first, then
//!   oldest first.
//!
//! A `Jar` is not thread-safe; `http.zig` and the Android JNI bridge guard their jar with a lock.
const std = @import("std");
const Allocator = std.mem.Allocator;
const psl = @import("psl");

/// The most cookies kept; a new one over this evicts the oldest.
pub const max_cookies = 512;

const Cookie = struct {
    name: []u8,
    value: []u8,
    /// The host (host-only) or the `Domain` attribute, lowercase.
    domain: []u8,
    host_only: bool,
    path: []u8,
    secure: bool,
    /// Unix seconds; `null` lasts for the run.
    expires: ?i64,

    fn free(c: Cookie, gpa: Allocator) void {
        gpa.free(c.name);
        gpa.free(c.value);
        gpa.free(c.domain);
        gpa.free(c.path);
    }
};

pub const Jar = struct {
    gpa: Allocator,
    /// Oldest first.
    cookies: std.ArrayList(Cookie) = .empty,

    pub fn init(gpa: Allocator) Jar {
        return .{ .gpa = gpa };
    }

    pub fn deinit(j: *Jar) void {
        j.clear();
        j.cookies.deinit(j.gpa);
    }

    pub fn clear(j: *Jar) void {
        for (j.cookies.items) |c| c.free(j.gpa);
        j.cookies.clearRetainingCapacity();
    }

    /// Keep the cookie of one `Set-Cookie` value, received for `url` at Unix time `now` (or
    /// refuse it, or delete the cookie it expires).
    pub fn set(j: *Jar, url: []const u8, set_cookie: []const u8, now: i64) Allocator.Error!void {
        var hb: [max_host]u8 = undefined;
        const t = Target.parse(url, &hb) orelse return;
        var parts = std.mem.splitScalar(u8, set_cookie, ';');
        const nv = parts.first();
        const eq = std.mem.indexOfScalar(u8, nv, '=') orelse return;
        const name = std.mem.trim(u8, nv[0..eq], " \t");
        const value = std.mem.trim(u8, nv[eq + 1 ..], " \t");
        if (name.len == 0) return;

        var domain_buf: [max_host]u8 = undefined;
        var domain: ?[]const u8 = null;
        var path: ?[]const u8 = null;
        var secure = false;
        var max_age: ?i64 = null;
        var expires: ?i64 = null;
        while (parts.next()) |attr| {
            const kv = std.mem.indexOfScalar(u8, attr, '=');
            const k = std.mem.trim(u8, if (kv) |i| attr[0..i] else attr, " \t");
            const v = std.mem.trim(u8, if (kv) |i| attr[i + 1 ..] else "", " \t");
            if (std.ascii.eqlIgnoreCase(k, "domain")) {
                const d = std.mem.trimStart(u8, v, ".");
                domain = if (d.len == 0 or d.len > domain_buf.len) null else std.ascii.lowerString(&domain_buf, d);
            } else if (std.ascii.eqlIgnoreCase(k, "path")) {
                path = if (std.mem.startsWith(u8, v, "/")) v else null;
            } else if (std.ascii.eqlIgnoreCase(k, "secure")) {
                secure = true;
            } else if (std.ascii.eqlIgnoreCase(k, "max-age")) {
                max_age = std.fmt.parseInt(i64, v, 10) catch null;
            } else if (std.ascii.eqlIgnoreCase(k, "expires")) {
                expires = parseDate(v);
            }
        }

        var host_only = true;
        var cdomain: []const u8 = t.host;
        if (domain) |d| {
            if (std.mem.indexOfScalar(u8, d, '.') == null or isIp(d)) return;
            if (psl.isPublicSuffix(d)) {
                // A public suffix is no cookie domain: only the host that is that suffix may
                // set it, and then for itself alone (as browsers do).
                if (!std.mem.eql(u8, d, t.host)) return;
            } else {
                if (!domainMatches(t.host, d)) return;
                cdomain = d;
                host_only = false;
            }
        }
        if (secure and !t.https) return;
        if (max_age) |n| expires = if (n <= 0) std.math.minInt(i64) else now +| n;
        const cpath = path orelse defaultPath(t.path);

        var at: ?usize = null;
        for (j.cookies.items, 0..) |c, i| {
            if (std.mem.eql(u8, c.name, name) and std.mem.eql(u8, c.domain, cdomain) and c.host_only == host_only and std.mem.eql(u8, c.path, cpath)) {
                at = i;
                break;
            }
        }
        if (expires) |e| if (e <= now) {
            if (at) |i| j.cookies.orderedRemove(i).free(j.gpa);
            return;
        };
        const name_dup = try j.gpa.dupe(u8, name);
        errdefer j.gpa.free(name_dup);
        const value_dup = try j.gpa.dupe(u8, value);
        errdefer j.gpa.free(value_dup);
        const domain_dup = try j.gpa.dupe(u8, cdomain);
        errdefer j.gpa.free(domain_dup);
        const path_dup = try j.gpa.dupe(u8, cpath);
        errdefer j.gpa.free(path_dup);
        const c: Cookie = .{ .name = name_dup, .value = value_dup, .domain = domain_dup, .host_only = host_only, .path = path_dup, .secure = secure, .expires = expires };
        if (at) |i| {
            j.cookies.items[i].free(j.gpa);
            j.cookies.items[i] = c;
        } else {
            if (j.cookies.items.len == max_cookies) j.cookies.orderedRemove(0).free(j.gpa);
            try j.cookies.append(j.gpa, c);
        }
    }

    /// The `Cookie` header value for a request to `url` at `now`, if any cookie applies; owned
    /// by the caller (`a`).
    pub fn header(j: *Jar, a: Allocator, url: []const u8, now: i64) Allocator.Error!?[]u8 {
        var hb: [max_host]u8 = undefined;
        const t = Target.parse(url, &hb) orelse return null;
        // Drop what expired.
        var i: usize = 0;
        while (i < j.cookies.items.len) {
            if (j.cookies.items[i].expires) |e| if (e <= now) {
                j.cookies.orderedRemove(i).free(j.gpa);
                continue;
            };
            i += 1;
        }
        var hits: std.ArrayList(*const Cookie) = .empty;
        defer hits.deinit(a);
        for (j.cookies.items) |*c| {
            const host_ok = if (c.host_only) std.mem.eql(u8, t.host, c.domain) else domainMatches(t.host, c.domain);
            if (host_ok and pathMatches(t.path, c.path) and (t.https or !c.secure)) try hits.append(a, c);
        }
        if (hits.items.len == 0) return null;
        // Longest path first, oldest first among equals (a stable insertion sort).
        var k: usize = 1;
        while (k < hits.items.len) : (k += 1) {
            const x = hits.items[k];
            var m = k;
            while (m > 0 and hits.items[m - 1].path.len < x.path.len) : (m -= 1) hits.items[m] = hits.items[m - 1];
            hits.items[m] = x;
        }
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(a);
        for (hits.items, 0..) |c, n| {
            if (n != 0) try out.appendSlice(a, "; ");
            try out.appendSlice(a, c.name);
            try out.append(a, '=');
            try out.appendSlice(a, c.value);
        }
        return try out.toOwnedSlice(a);
    }
};

const max_host = 255;

/// The parts of an absolute URL that cookies look at; `host` is lowercase, in the caller's buffer.
const Target = struct {
    https: bool,
    host: []const u8,
    path: []const u8,

    fn parse(url: []const u8, buf: *[max_host]u8) ?Target {
        const sep = std.mem.indexOf(u8, url, "://") orelse return null;
        const scheme = url[0..sep];
        const rest = url[sep + 3 ..];
        const https = std.ascii.eqlIgnoreCase(scheme, "https");
        if (!https and !std.ascii.eqlIgnoreCase(scheme, "http")) return null;
        const end = std.mem.indexOfAny(u8, rest, "/?#") orelse rest.len;
        const auth = rest[0..end];
        const tail = rest[end..];
        const hostport = if (std.mem.lastIndexOfScalar(u8, auth, '@')) |i| auth[i + 1 ..] else auth;
        const host = if (std.mem.startsWith(u8, hostport, "[")) blk: {
            const close = std.mem.indexOfScalar(u8, hostport, ']') orelse return null;
            break :blk hostport[1..close];
        } else hostport[0 .. std.mem.indexOfScalar(u8, hostport, ':') orelse hostport.len];
        if (host.len == 0 or host.len > buf.len) return null;
        const path = tail[0 .. std.mem.indexOfAny(u8, tail, "?#") orelse tail.len];
        return .{ .https = https, .host = std.ascii.lowerString(buf, host), .path = if (path.len == 0) "/" else path };
    }
};

fn isIp(host: []const u8) bool {
    if (std.mem.indexOfScalar(u8, host, ':') != null) return true;
    if (std.mem.indexOfScalar(u8, host, '.') == null) return false;
    var it = std.mem.splitScalar(u8, host, '.');
    while (it.next()) |p| {
        if (p.len == 0) return false;
        for (p) |ch| if (!std.ascii.isDigit(ch)) return false;
    }
    return true;
}

fn domainMatches(host: []const u8, domain: []const u8) bool {
    if (std.mem.eql(u8, host, domain)) return true;
    return !isIp(host) and host.len > domain.len and std.mem.endsWith(u8, host, domain) and host[host.len - domain.len - 1] == '.';
}

fn pathMatches(request: []const u8, cookie: []const u8) bool {
    if (std.mem.eql(u8, request, cookie)) return true;
    return std.mem.startsWith(u8, request, cookie) and (std.mem.endsWith(u8, cookie, "/") or request[cookie.len] == '/');
}

/// The default path of a cookie: the request path up to, not including, its last `/`.
fn defaultPath(path: []const u8) []const u8 {
    const i = std.mem.lastIndexOfScalar(u8, path, '/') orelse return "/";
    return if (i > 0) path[0..i] else "/";
}

/// Days from 1970-01-01 of a civil date (proleptic Gregorian).
fn daysFromCivil(y_in: i64, m: i64, d: i64) i64 {
    const y = if (m <= 2) y_in - 1 else y_in;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const doy = @divFloor(153 * (if (m > 2) m - 3 else m + 9) + 2, 5) + d - 1;
    return era * 146097 + yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy - 719468;
}

/// An `Expires` date (`Sun, 06 Nov 1994 08:49:37 GMT`, and the `06-Nov-94` and asctime forms,
/// RFC 6265 5.1.1 without its error cases) as Unix seconds.
fn parseDate(s: []const u8) ?i64 {
    var time: ?i64 = null;
    var day: ?i64 = null;
    var month: ?i64 = null;
    var year: ?i64 = null;
    var i: usize = 0;
    while (i < s.len) {
        while (i < s.len and !(std.ascii.isAlphanumeric(s[i]) or s[i] == ':')) i += 1;
        const start = i;
        while (i < s.len and (std.ascii.isAlphanumeric(s[i]) or s[i] == ':')) i += 1;
        const tok = s[start..i];
        if (tok.len == 0) continue;
        const all_digits = for (tok) |ch| {
            if (!std.ascii.isDigit(ch)) break false;
        } else true;
        if (time == null and std.mem.indexOfScalar(u8, tok, ':') != null) {
            var p = std.mem.splitScalar(u8, tok, ':');
            const h = std.fmt.parseInt(i64, p.next() orelse "", 10) catch continue;
            const m = std.fmt.parseInt(i64, p.next() orelse "", 10) catch continue;
            const sec = std.fmt.parseInt(i64, p.next() orelse "", 10) catch continue;
            time = h * 3600 + m * 60 + sec;
        } else if (day == null and tok.len <= 2 and all_digits) {
            day = std.fmt.parseInt(i64, tok, 10) catch null;
        } else if (month == null and tok.len >= 3 and std.ascii.isAlphabetic(tok[0]) and std.ascii.isAlphabetic(tok[1]) and std.ascii.isAlphabetic(tok[2])) {
            const names = [_][]const u8{ "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec" };
            for (names, 1..) |nm, n| if (std.ascii.eqlIgnoreCase(tok[0..3], nm)) {
                month = @intCast(n);
            };
        } else if (year == null and tok.len >= 2 and tok.len <= 4 and all_digits) {
            const y = std.fmt.parseInt(i64, tok, 10) catch continue;
            year = if (tok.len <= 2) (if (y >= 70) 1900 + y else 2000 + y) else y;
        }
    }
    const d = day orelse return null;
    if (d < 1 or d > 31 or (year orelse return null) < 1601) return null;
    return daysFromCivil(year.?, month orelse return null, d) * 86400 + (time orelse return null);
}

// ---------------------------------------------------------------- tests

/// The case table shared with the Blitz host (`tests/dvui/net/cookie_cases.txt`): `reset`,
/// `time SECS`, `set URL | SET-COOKIE`, `get URL => COOKIE-HEADER` (`-`: none).
pub fn runTable(gpa: Allocator, table: []const u8) !usize {
    var jar = Jar.init(gpa);
    defer jar.deinit();
    var now: i64 = 0;
    var checks: usize = 0;
    var lines = std.mem.splitScalar(u8, table, '\n');
    var n: usize = 0;
    while (lines.next()) |raw| {
        n += 1;
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        const sp = std.mem.indexOfScalar(u8, line, ' ') orelse line.len;
        const cmd = line[0..sp];
        const rest = if (sp < line.len) line[sp + 1 ..] else "";
        if (std.mem.eql(u8, cmd, "reset")) {
            jar.clear();
        } else if (std.mem.eql(u8, cmd, "time")) {
            now = try std.fmt.parseInt(i64, rest, 10);
        } else if (std.mem.eql(u8, cmd, "set")) {
            const bar = std.mem.indexOf(u8, rest, " | ") orelse return error.BadTable;
            try jar.set(std.mem.trim(u8, rest[0..bar], " "), std.mem.trim(u8, rest[bar + 3 ..], " "), now);
        } else if (std.mem.eql(u8, cmd, "get")) {
            const arrow = std.mem.indexOf(u8, rest, " => ") orelse return error.BadTable;
            const want = std.mem.trim(u8, rest[arrow + 4 ..], " ");
            const got = try jar.header(gpa, std.mem.trim(u8, rest[0..arrow], " "), now);
            defer if (got) |g| gpa.free(g);
            const ok = if (got) |g| std.mem.eql(u8, g, want) else std.mem.eql(u8, want, "-");
            if (!ok) {
                std.debug.print("cookie_cases.txt line {d}: {s}\n  got: {?s}\n", .{ n, line, got });
                return error.CaseFailed;
            }
            checks += 1;
        } else {
            std.debug.print("cookie_cases.txt line {d}: {s}\n", .{ n, line });
            return error.BadTable;
        }
    }
    return checks;
}

test "dates, paths and hosts" {
    try std.testing.expectEqual(@as(?i64, 784111777), parseDate("Sun, 06 Nov 1994 08:49:37 GMT"));
    try std.testing.expectEqual(@as(?i64, 784111777), parseDate("Sunday, 06-Nov-94 08:49:37 GMT"));
    try std.testing.expectEqual(@as(?i64, 784111777), parseDate("Sun Nov  6 08:49:37 1994"));
    try std.testing.expectEqual(@as(?i64, null), parseDate("soon"));
    try std.testing.expectEqualStrings("/a", defaultPath("/a/b"));
    try std.testing.expectEqualStrings("/", defaultPath("/a"));
    try std.testing.expectEqualStrings("/", defaultPath("/"));
    try std.testing.expect(isIp("10.0.0.1") and isIp("::1") and !isIp("a.test") and !isIp("1.test"));
}
