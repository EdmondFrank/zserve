const std = @import("std");
const Io = std.Io;

/// Maximum request body size (10MB) to prevent DoS attacks
const MAX_BODY_SIZE = 10 * 1024 * 1024;

const url = @import("url.zig");
const http = @import("http.zig");
const directory = @import("directory.zig");
const file_server = @import("file_server.zig");
const upload = @import("upload.zig");
const delete_file = @import("delete.zig");
const tail = @import("tail.zig");
const truncate_file = @import("truncate.zig");
const execute = @import("execute.zig");
const git_view = @import("git_view.zig");
const git = @import("git.zig");
const terminal = @import("terminal.zig");
const terminal_view = @import("terminal_view.zig");
const editor_view = @import("editor_view.zig");

pub const ConnectionContext = struct {
    allocator: std.mem.Allocator,
    io: Io,
    stream: Io.net.Stream,
    root_dir: Io.Dir,
    root_path: []const u8,
    enable_terminal: bool,
    weather_banner: ?[]const u8,
};

/// Handle a connection
pub fn handleConnection(ctx: ConnectionContext) !void {
    defer ctx.stream.close(ctx.io);

    // Create reader with buffer
    var read_buf: [8192]u8 = undefined;
    var stream_reader = ctx.stream.reader(ctx.io, &read_buf);

    // Create a temporary writer to capture request
    var req_buf: [8192]u8 = undefined;
    var temp_writer = Io.Writer.fixed(&req_buf);

    // Wait for data to be available before reading.
    // This avoids EAGAIN panics from the Zig stdlib's netReadPosix when
    // SO_RCVTIMEO is not set and the socket has no data yet (e.g. keep-alive
    // connections where the browser opens a socket but doesn't send immediately).
    var poll_fds = [_]std.posix.pollfd{
        .{ .fd = ctx.stream.socket.handle, .events = std.posix.POLL.IN, .revents = 0 },
    };
    const poll_result = std.posix.poll(&poll_fds, 30000) catch {
        return; // poll error, close connection
    };
    if (poll_result == 0) {
        return; // 30s timeout, client didn't send anything
    }
    if (poll_fds[0].revents & (std.posix.POLL.ERR | std.posix.POLL.HUP) != 0) {
        return; // connection error or hangup
    }

    // Read request data using stream
    const n = stream_reader.interface.stream(&temp_writer, .limited(8192)) catch |err| {
        std.debug.print("Error reading from stream: {s}\n", .{@errorName(err)});
        return;
    };
    const request_raw = req_buf[0..n];

    // Parse HTTP request
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();

    const request = http.parseRequest(arena.allocator(), request_raw) catch |err| {
        std.debug.print("Error parsing request: {s}\n", .{@errorName(err)});
        http.sendBadRequest(ctx.stream, ctx.io, "Invalid HTTP request") catch {};
        return;
    };

    std.debug.print("{s} {s}\n", .{ request.method.toString(), request.path });

    // Handle file upload endpoint
    if (request.method == .POST and std.mem.eql(u8, request.path, "/upload")) {
        // Read the full request body for upload
        // Use arena allocator so the body is freed automatically when the arena is deinitialized
        const body = readRequestBody(arena.allocator(), &stream_reader, &request, request_raw) catch |err| {
            if (err == error.RequestTooLarge) {
                http.sendErrorResponse(ctx.stream, ctx.io, .payload_too_large, "Request body too large (max 10MB)") catch {};
            } else {
                std.debug.print("Error reading request body: {s}\n", .{@errorName(err)});
            }
            return;
        };
        upload.handleUpload(ctx.io, arena.allocator(), ctx.stream, ctx.root_dir, request, body) catch |err| {
            std.debug.print("Error handling upload: {s}\n", .{@errorName(err)});
        };
        return;
    }

    // Handle file delete endpoint
    if (request.method == .DELETE) {
        // URL decode the path
        const decoded_path = url.decode(arena.allocator(), request.path) catch |err| {
            std.debug.print("Error decoding URL: {s}\n", .{@errorName(err)});
            http.sendBadRequest(ctx.stream, ctx.io, "Invalid URL encoding") catch {};
            return;
        };

        // Check for directory traversal attacks
        if (url.hasTraversal(decoded_path)) {
            http.sendNotFound(ctx.stream, ctx.io) catch {};
            return;
        }

        // Normalize path (remove leading /)
        const path = if (std.mem.startsWith(u8, decoded_path, "/"))
            decoded_path[1..]
        else
            decoded_path;

        delete_file.handleDelete(ctx.io, arena.allocator(), ctx.stream, ctx.root_dir, path) catch |err| {
            std.debug.print("Error handling delete: {s}\n", .{@errorName(err)});
        };
        return;
    }

    // Handle file truncate endpoint
    if (request.method == .POST and std.mem.startsWith(u8, request.path, "/truncate?file=")) {
        const encoded_file_path = request.path[15..]; // Skip "/truncate?file="

        // URL decode the file path
        const file_path = url.decode(arena.allocator(), encoded_file_path) catch |err| {
            std.debug.print("Error decoding URL: {s}\n", .{@errorName(err)});
            http.sendBadRequest(ctx.stream, ctx.io, "Invalid URL encoding") catch {};
            return;
        };

        // Check for directory traversal attacks
        if (url.hasTraversal(file_path)) {
            http.sendNotFound(ctx.stream, ctx.io) catch {};
            return;
        }

        // Normalize path (remove leading /)
        const path = if (std.mem.startsWith(u8, file_path, "/"))
            file_path[1..]
        else
            file_path;

        truncate_file.handleTruncate(ctx.io, arena.allocator(), ctx.stream, ctx.root_dir, path) catch |err| {
            std.debug.print("Error handling truncate: {s}\n", .{@errorName(err)});
        };
        return;
    }

    // Handle tail endpoint (log file streaming)
    if (std.mem.startsWith(u8, request.path, "/tail")) {
        if (std.mem.startsWith(u8, request.path, "/tail/stream")) {
            // Get file path from query strings
            const query_start = std.mem.indexOf(u8, request.path, "?file=");
            if (query_start) |idx| {
                const file_path = request.path[idx + 6 ..]; // Skip "?file="
                tail.handleTailStream(ctx.io, arena.allocator(), ctx.stream, ctx.root_dir, file_path) catch |err| {
                    std.debug.print("Error handling tail stream: {s}\n", .{@errorName(err)});
                };
            } else {
                http.sendBadRequest(ctx.stream, ctx.io, "Missing file parameter") catch {};
            }
        } else if (std.mem.startsWith(u8, request.path, "/tail?file=")) {
            const encoded_file_path = request.path[11..]; // Skip "/tail?file="
            // URL decode the file path
            const file_path = url.decode(arena.allocator(), encoded_file_path) catch |err| {
                std.debug.print("Error decoding URL: {s}\n", .{@errorName(err)});
                http.sendBadRequest(ctx.stream, ctx.io, "Invalid URL encoding") catch {};
                return;
            };
            tail.handleTail(ctx.io, arena.allocator(), ctx.stream, ctx.root_dir, file_path) catch |err| {
                std.debug.print("Error handling tail: {s}\n", .{@errorName(err)});
            };
        } else {
            http.sendBadRequest(ctx.stream, ctx.io, "Invalid tail endpoint") catch {};
        }
        return;
    }

    // Handle execute endpoint (shell script execution)
    if (std.mem.startsWith(u8, request.path, "/execute?file=")) {
        const file_path = request.path[14..]; // Skip "/execute?file="
        // URL decode the file path
        const decoded_file_path = url.decode(arena.allocator(), file_path) catch |err| {
            std.debug.print("Error decoding URL: {s}\n", .{@errorName(err)});
            http.sendBadRequest(ctx.stream, ctx.io, "Invalid URL encoding") catch {};
            return;
        };

        // Check for directory traversal attacks
        if (url.hasTraversal(decoded_file_path)) {
            http.sendNotFound(ctx.stream, ctx.io) catch {};
            return;
        }

        execute.handleExecute(ctx.io, arena.allocator(), ctx.stream, ctx.root_dir, decoded_file_path) catch |err| {
            std.debug.print("Error handling execute: {s}\n", .{@errorName(err)});
        };
        return;
    }

    // Handle download endpoint
    if (std.mem.startsWith(u8, request.path, "/download?file=")) {
        const file_path = request.path[15..]; // Skip "/download?file="
        // URL decode the file path
        const decoded_file_path = url.decode(arena.allocator(), file_path) catch |err| {
            std.debug.print("Error decoding URL: {s}\n", .{@errorName(err)});
            http.sendBadRequest(ctx.stream, ctx.io, "Invalid URL encoding") catch {};
            return;
        };

        // Check for directory traversal attacks
        if (url.hasTraversal(decoded_file_path)) {
            http.sendNotFound(ctx.stream, ctx.io) catch {};
            return;
        }

        file_server.serveDownload(ctx.io, ctx.stream, decoded_file_path, ctx.root_dir) catch |err| {
            std.debug.print("Error handling download: {s}\n", .{@errorName(err)});
        };
        return;
    }

    // Handle git view endpoints
    if (std.mem.eql(u8, request.path, "/__git__") or std.mem.eql(u8, request.path, "/__git__/") or
        std.mem.startsWith(u8, request.path, "/__git__?"))
    {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";
        const resolved = resolveGitDir(ctx.io, arena.allocator(), ctx.root_dir, query);
        defer if (resolved.must_close) resolved.dir.close(ctx.io);

        // For the git view, we need the dir_path relative to root_dir (for the back link)
        // When git root is above root_dir, use "." since the view is at root level
        const git_root_abs_val: ?[]const u8 = if (extractQueryParam(query, "git_root_abs")) |encoded|
            url.decode(arena.allocator(), encoded) catch null
        else
            null;
        const has_abs = git_root_abs_val != null;
        const dir_path: []const u8 = if (has_abs) "." else blk: {
            const encoded = extractQueryParam(query, "path") orelse ".";
            break :blk url.decode(arena.allocator(), encoded) catch ".";
        };
        const safe_git_path = if (std.mem.startsWith(u8, dir_path, "/")) dir_path[1..] else dir_path;
        if (!has_abs and url.hasTraversal(safe_git_path)) {
            http.sendNotFound(ctx.stream, ctx.io) catch {};
            return;
        }

        git_view.serveGitView(ctx.io, arena.allocator(), ctx.stream, resolved.dir, safe_git_path, git_root_abs_val) catch |err| {
            std.debug.print("Error serving git view: {s}\n", .{@errorName(err)});
        };
        return;
    }

    if (std.mem.startsWith(u8, request.path, "/__git__/diff")) {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";
        const file_encoded = extractQueryParam(query, "file") orelse "";
        const untracked_str = extractQueryParam(query, "untracked") orelse "0";
        const is_untracked = std.mem.eql(u8, untracked_str, "1");

        const file_path = url.decode(arena.allocator(), file_encoded) catch |err| {
            std.debug.print("Error decoding git diff path: {s}\n", .{@errorName(err)});
            http.sendBadRequest(ctx.stream, ctx.io, "Invalid URL encoding") catch {};
            return;
        };

        if (url.hasTraversal(file_path)) {
            http.sendNotFound(ctx.stream, ctx.io) catch {};
            return;
        }

        const resolved = resolveGitDir(ctx.io, arena.allocator(), ctx.root_dir, query);
        defer if (resolved.must_close) resolved.dir.close(ctx.io);

        git_view.serveGitDiff(ctx.io, arena.allocator(), ctx.stream, resolved.dir, file_path, is_untracked) catch |err| {
            std.debug.print("Error serving git diff: {s}\n", .{@errorName(err)});
        };
        return;
    }

    if (std.mem.startsWith(u8, request.path, "/__git__/commit-diff")) {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";
        const hash_encoded = extractQueryParam(query, "hash") orelse "";

        const commit_hash = url.decode(arena.allocator(), hash_encoded) catch |err| {
            std.debug.print("Error decoding commit hash: {s}\n", .{@errorName(err)});
            http.sendBadRequest(ctx.stream, ctx.io, "Invalid URL encoding") catch {};
            return;
        };

        const resolved = resolveGitDir(ctx.io, arena.allocator(), ctx.root_dir, query);
        defer if (resolved.must_close) resolved.dir.close(ctx.io);

        git_view.serveCommitDiff(ctx.io, arena.allocator(), ctx.stream, resolved.dir, commit_hash) catch |err| {
            std.debug.print("Error serving commit diff: {s}\n", .{@errorName(err)});
        };
        return;
    }

    // Handle git stage-batch endpoint (must be before /__git__/stage due to startsWith)
    if (request.method == .POST and std.mem.startsWith(u8, request.path, "/__git__/stage-batch")) {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";

        const body = readRequestBody(arena.allocator(), &stream_reader, &request, request_raw) catch |err| {
            if (err == error.RequestTooLarge) {
                http.sendErrorResponse(ctx.stream, ctx.io, .payload_too_large, "Request body too large") catch {};
            } else {
                http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Failed to read request body") catch {};
            }
            return;
        };

        const file_paths = extractJsonStringArray(arena.allocator(), body, "files") catch |err| {
            std.debug.print("Error parsing files array: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Missing or invalid 'files' array") catch {};
            return;
        };
        defer {
            for (file_paths) |fp| arena.allocator().free(fp);
            arena.allocator().free(file_paths);
        }

        // Validate path traversal for each file
        for (file_paths) |fp| {
            if (url.hasTraversal(fp)) {
                http.sendNotFound(ctx.stream, ctx.io) catch {};
                return;
            }
        }

        const resolved = resolveGitDir(ctx.io, arena.allocator(), ctx.root_dir, query);
        defer if (resolved.must_close) resolved.dir.close(ctx.io);

        git.stageFiles(ctx.io, arena.allocator(), resolved.dir, file_paths) catch |err| {
            std.debug.print("Error staging files: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to stage files") catch {};
            return;
        };

        try http.sendResponseHeaders(ctx.stream, ctx.io, .ok, &[_]struct { []const u8, []const u8 }{
            .{ "Content-Type", "application/json" },
        });
        var write_buf_sb: [1024]u8 = undefined;
        var stream_writer_sb = ctx.stream.writer(ctx.io, &write_buf_sb);
        try stream_writer_sb.interface.writeAll("{\"success\":true}");
        try stream_writer_sb.interface.flush();
        return;
    }

    // Handle git unstage-batch endpoint (must be before /__git__/unstage due to startsWith)
    if (request.method == .POST and std.mem.startsWith(u8, request.path, "/__git__/unstage-batch")) {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";

        const body = readRequestBody(arena.allocator(), &stream_reader, &request, request_raw) catch |err| {
            if (err == error.RequestTooLarge) {
                http.sendErrorResponse(ctx.stream, ctx.io, .payload_too_large, "Request body too large") catch {};
            } else {
                http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Failed to read request body") catch {};
            }
            return;
        };

        const file_paths = extractJsonStringArray(arena.allocator(), body, "files") catch |err| {
            std.debug.print("Error parsing files array: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Missing or invalid 'files' array") catch {};
            return;
        };
        defer {
            for (file_paths) |fp| arena.allocator().free(fp);
            arena.allocator().free(file_paths);
        }

        for (file_paths) |fp| {
            if (url.hasTraversal(fp)) {
                http.sendNotFound(ctx.stream, ctx.io) catch {};
                return;
            }
        }

        const resolved = resolveGitDir(ctx.io, arena.allocator(), ctx.root_dir, query);
        defer if (resolved.must_close) resolved.dir.close(ctx.io);

        git.unstageFiles(ctx.io, arena.allocator(), resolved.dir, file_paths) catch |err| {
            std.debug.print("Error unstaging files: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to unstage files") catch {};
            return;
        };

        try http.sendResponseHeaders(ctx.stream, ctx.io, .ok, &[_]struct { []const u8, []const u8 }{
            .{ "Content-Type", "application/json" },
        });
        var write_buf_ub: [1024]u8 = undefined;
        var stream_writer_ub = ctx.stream.writer(ctx.io, &write_buf_ub);
        try stream_writer_ub.interface.writeAll("{\"success\":true}");
        try stream_writer_ub.interface.flush();
        return;
    }

    // Handle git restore-batch endpoint (must be before /__git__/restore due to startsWith)
    if (request.method == .POST and std.mem.startsWith(u8, request.path, "/__git__/restore-batch")) {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";

        const body = readRequestBody(arena.allocator(), &stream_reader, &request, request_raw) catch |err| {
            if (err == error.RequestTooLarge) {
                http.sendErrorResponse(ctx.stream, ctx.io, .payload_too_large, "Request body too large") catch {};
            } else {
                http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Failed to read request body") catch {};
            }
            return;
        };

        const file_paths = extractJsonStringArray(arena.allocator(), body, "files") catch |err| {
            std.debug.print("Error parsing files array: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Missing or invalid 'files' array") catch {};
            return;
        };
        defer {
            for (file_paths) |fp| arena.allocator().free(fp);
            arena.allocator().free(file_paths);
        }

        for (file_paths) |fp| {
            if (url.hasTraversal(fp)) {
                http.sendNotFound(ctx.stream, ctx.io) catch {};
                return;
            }
        }

        const resolved = resolveGitDir(ctx.io, arena.allocator(), ctx.root_dir, query);
        defer if (resolved.must_close) resolved.dir.close(ctx.io);

        git.restoreFiles(ctx.io, arena.allocator(), resolved.dir, file_paths) catch |err| {
            std.debug.print("Error restoring files: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to restore files") catch {};
            return;
        };

        try http.sendResponseHeaders(ctx.stream, ctx.io, .ok, &[_]struct { []const u8, []const u8 }{
            .{ "Content-Type", "application/json" },
        });
        var write_buf_rb: [1024]u8 = undefined;
        var stream_writer_rb = ctx.stream.writer(ctx.io, &write_buf_rb);
        try stream_writer_rb.interface.writeAll("{\"success\":true}");
        try stream_writer_rb.interface.flush();
        return;
    }

    // Handle git stage endpoint
    if (request.method == .POST and std.mem.startsWith(u8, request.path, "/__git__/stage")) {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";
        const file_encoded = extractQueryParam(query, "file") orelse "";

        const file_path = url.decode(arena.allocator(), file_encoded) catch |err| {
            std.debug.print("Error decoding file path: {s}\n", .{@errorName(err)});
            http.sendBadRequest(ctx.stream, ctx.io, "Invalid URL encoding") catch {};
            return;
        };

        if (url.hasTraversal(file_path)) {
            http.sendNotFound(ctx.stream, ctx.io) catch {};
            return;
        }

        const resolved = resolveGitDir(ctx.io, arena.allocator(), ctx.root_dir, query);
        defer if (resolved.must_close) resolved.dir.close(ctx.io);

        git.stageFile(ctx.io, arena.allocator(), resolved.dir, file_path) catch |err| {
            std.debug.print("Error staging file: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to stage file") catch {};
            return;
        };

        try http.sendResponseHeaders(ctx.stream, ctx.io, .ok, &[_]struct { []const u8, []const u8 }{
            .{ "Content-Type", "application/json" },
        });
        var write_buf: [1024]u8 = undefined;
        var stream_writer = ctx.stream.writer(ctx.io, &write_buf);
        try stream_writer.interface.writeAll("{\"success\":true}");
        try stream_writer.interface.flush();
        return;
    }

    // Handle git unstage endpoint
    if (request.method == .POST and std.mem.startsWith(u8, request.path, "/__git__/unstage")) {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";
        const file_encoded = extractQueryParam(query, "file") orelse "";

        const file_path = url.decode(arena.allocator(), file_encoded) catch |err| {
            std.debug.print("Error decoding file path: {s}\n", .{@errorName(err)});
            http.sendBadRequest(ctx.stream, ctx.io, "Invalid URL encoding") catch {};
            return;
        };

        if (url.hasTraversal(file_path)) {
            http.sendNotFound(ctx.stream, ctx.io) catch {};
            return;
        }

        const resolved = resolveGitDir(ctx.io, arena.allocator(), ctx.root_dir, query);
        defer if (resolved.must_close) resolved.dir.close(ctx.io);

        git.unstageFile(ctx.io, arena.allocator(), resolved.dir, file_path) catch |err| {
            std.debug.print("Error unstaging file: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to unstage file") catch {};
            return;
        };

        try http.sendResponseHeaders(ctx.stream, ctx.io, .ok, &[_]struct { []const u8, []const u8 }{
            .{ "Content-Type", "application/json" },
        });
        var write_buf: [1024]u8 = undefined;
        var stream_writer = ctx.stream.writer(ctx.io, &write_buf);
        try stream_writer.interface.writeAll("{\"success\":true}");
        try stream_writer.interface.flush();
        return;
    }

    // Handle git restore endpoint (discard working-tree changes)
    if (request.method == .POST and std.mem.startsWith(u8, request.path, "/__git__/restore")) {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";
        const file_encoded = extractQueryParam(query, "file") orelse "";

        const file_path = url.decode(arena.allocator(), file_encoded) catch |err| {
            std.debug.print("Error decoding file path: {s}\n", .{@errorName(err)});
            http.sendBadRequest(ctx.stream, ctx.io, "Invalid URL encoding") catch {};
            return;
        };

        if (url.hasTraversal(file_path)) {
            http.sendNotFound(ctx.stream, ctx.io) catch {};
            return;
        }

        const resolved = resolveGitDir(ctx.io, arena.allocator(), ctx.root_dir, query);
        defer if (resolved.must_close) resolved.dir.close(ctx.io);

        git.restoreFile(ctx.io, arena.allocator(), resolved.dir, file_path) catch |err| {
            std.debug.print("Error restoring file: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to restore file") catch {};
            return;
        };

        try http.sendResponseHeaders(ctx.stream, ctx.io, .ok, &[_]struct { []const u8, []const u8 }{
            .{ "Content-Type", "application/json" },
        });
        var write_buf_r: [1024]u8 = undefined;
        var stream_writer_r = ctx.stream.writer(ctx.io, &write_buf_r);
        try stream_writer_r.interface.writeAll("{\"success\":true}");
        try stream_writer_r.interface.flush();
        return;
    }

    // Handle git commit endpoint
    if (request.method == .POST and std.mem.startsWith(u8, request.path, "/__git__/commit")) {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";

        // Read the request body for the commit message
        const body = readRequestBody(arena.allocator(), &stream_reader, &request, request_raw) catch |err| {
            if (err == error.RequestTooLarge) {
                http.sendErrorResponse(ctx.stream, ctx.io, .payload_too_large, "Request body too large") catch {};
            } else {
                std.debug.print("Error reading commit request body: {s}\n", .{@errorName(err)});
                http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Failed to read request body") catch {};
            }
            return;
        };

        // Parse JSON body to extract message
        const message = extractJsonString(body, "message") orelse {
            http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Missing 'message' field in request body") catch {};
            return;
        };

        if (message.len == 0) {
            http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Commit message cannot be empty") catch {};
            return;
        }

        if (message.len > 4096) {
            http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Commit message too long (max 4096 bytes)") catch {};
            return;
        }

        const resolved = resolveGitDir(ctx.io, arena.allocator(), ctx.root_dir, query);
        defer if (resolved.must_close) resolved.dir.close(ctx.io);

        const output = git.commitGit(ctx.io, arena.allocator(), resolved.dir, message) catch |err| {
            std.debug.print("Error committing: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to commit") catch {};
            return;
        };
        defer arena.allocator().free(output);

        try http.sendResponseHeaders(ctx.stream, ctx.io, .ok, &[_]struct { []const u8, []const u8 }{
            .{ "Content-Type", "application/json" },
        });
        var write_buf_c: [8192]u8 = undefined;
        var stream_writer_c = ctx.stream.writer(ctx.io, &write_buf_c);
        // Build JSON response with success and output
        try stream_writer_c.interface.writeAll("{\"success\":true,\"output\":\"");
        // Escape the output for JSON
        for (output) |c| {
            switch (c) {
                '"' => try stream_writer_c.interface.writeAll("\\\""),
                '\\' => try stream_writer_c.interface.writeAll("\\\\"),
                '\n' => try stream_writer_c.interface.writeAll("\\n"),
                '\r' => try stream_writer_c.interface.writeAll("\\r"),
                '\t' => try stream_writer_c.interface.writeAll("\\t"),
                else => {
                    var byte: [1]u8 = .{c};
                    try stream_writer_c.interface.writeAll(&byte);
                },
            }
        }
        try stream_writer_c.interface.writeAll("\"}");
        try stream_writer_c.interface.flush();
        return;
    }

    // Handle git remotes endpoint
    if (request.method == .GET and std.mem.startsWith(u8, request.path, "/__git__/remotes")) {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";

        const resolved = resolveGitDir(ctx.io, arena.allocator(), ctx.root_dir, query);
        defer if (resolved.must_close) resolved.dir.close(ctx.io);

        const remotes = git.getRemotes(ctx.io, arena.allocator(), resolved.dir) catch |err| {
            std.debug.print("Error getting remotes: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to get remotes") catch {};
            return;
        };
        defer {
            for (remotes) |r| arena.allocator().free(r);
            arena.allocator().free(remotes);
        }

        try http.sendResponseHeaders(ctx.stream, ctx.io, .ok, &[_]struct { []const u8, []const u8 }{
            .{ "Content-Type", "application/json" },
        });
        var write_buf_rem: [4096]u8 = undefined;
        var stream_writer_rem = ctx.stream.writer(ctx.io, &write_buf_rem);
        // Build JSON: {"remotes":["origin",...]}
        try stream_writer_rem.interface.writeAll("{\"remotes\":[");
        for (remotes, 0..) |r, i| {
            if (i > 0) try stream_writer_rem.interface.writeAll(",");
            try stream_writer_rem.interface.writeAll("\"");
            for (r) |c| {
                switch (c) {
                    '"' => try stream_writer_rem.interface.writeAll("\\\""),
                    '\\' => try stream_writer_rem.interface.writeAll("\\\\"),
                    else => {
                        var byte: [1]u8 = .{c};
                        try stream_writer_rem.interface.writeAll(&byte);
                    },
                }
            }
            try stream_writer_rem.interface.writeAll("\"");
        }
        try stream_writer_rem.interface.writeAll("]}");
        try stream_writer_rem.interface.flush();
        return;
    }

    // Handle git push endpoint
    if (request.method == .POST and std.mem.startsWith(u8, request.path, "/__git__/push")) {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";

        // Read the request body
        const body = readRequestBody(arena.allocator(), &stream_reader, &request, request_raw) catch |err| {
            if (err == error.RequestTooLarge) {
                http.sendErrorResponse(ctx.stream, ctx.io, .payload_too_large, "Request body too large") catch {};
            } else {
                std.debug.print("Error reading push request body: {s}\n", .{@errorName(err)});
                http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Failed to read request body") catch {};
            }
            return;
        };

        // Parse JSON body to extract remote and branch
        const remote = extractJsonString(body, "remote") orelse {
            http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Missing 'remote' field in request body") catch {};
            return;
        };

        const branch = extractJsonString(body, "branch") orelse {
            http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Missing 'branch' field in request body") catch {};
            return;
        };

        if (remote.len == 0) {
            http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Remote name cannot be empty") catch {};
            return;
        }

        if (branch.len == 0) {
            http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Branch name cannot be empty") catch {};
            return;
        }

        const resolved = resolveGitDir(ctx.io, arena.allocator(), ctx.root_dir, query);
        defer if (resolved.must_close) resolved.dir.close(ctx.io);

        // Validate remote exists
        const valid_remotes = git.getRemotes(ctx.io, arena.allocator(), resolved.dir) catch &[_][]const u8{};
        defer {
            for (valid_remotes) |r| arena.allocator().free(r);
            if (valid_remotes.len > 0) arena.allocator().free(valid_remotes);
        }

        var remote_valid = false;
        for (valid_remotes) |r| {
            if (std.mem.eql(u8, r, remote)) {
                remote_valid = true;
                break;
            }
        }

        if (!remote_valid) {
            http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Invalid remote name") catch {};
            return;
        }

        const output = git.pushToRemote(ctx.io, arena.allocator(), resolved.dir, remote, branch) catch |err| {
            std.debug.print("Error pushing: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to push to remote") catch {};
            return;
        };
        defer arena.allocator().free(output);

        try http.sendResponseHeaders(ctx.stream, ctx.io, .ok, &[_]struct { []const u8, []const u8 }{
            .{ "Content-Type", "application/json" },
        });
        var write_buf_p: [8192]u8 = undefined;
        var stream_writer_p = ctx.stream.writer(ctx.io, &write_buf_p);
        try stream_writer_p.interface.writeAll("{\"success\":true,\"output\":\"");
        for (output) |c| {
            switch (c) {
                '"' => try stream_writer_p.interface.writeAll("\\\""),
                '\\' => try stream_writer_p.interface.writeAll("\\\\"),
                '\n' => try stream_writer_p.interface.writeAll("\\n"),
                '\r' => try stream_writer_p.interface.writeAll("\\r"),
                '\t' => try stream_writer_p.interface.writeAll("\\t"),
                else => {
                    var byte: [1]u8 = .{c};
                    try stream_writer_p.interface.writeAll(&byte);
                },
            }
        }
        try stream_writer_p.interface.writeAll("\"}");
        try stream_writer_p.interface.flush();
        return;
    }

    // Handle terminal endpoints (web terminal via wterm)
    if (ctx.enable_terminal) {
        // WebSocket upgrade endpoint for terminal sessions
        if (std.mem.startsWith(u8, request.path, "/__terminal__/ws") or
            std.mem.startsWith(u8, request.path, "/__terminal/ws"))
        {
            // Check for WebSocket upgrade headers (case-insensitive per RFC 6455)
            const upgrade_header = request.headers.get("Upgrade") orelse "";
            if (!std.ascii.eqlIgnoreCase(upgrade_header, "websocket"))
            {
                http.sendBadRequest(ctx.stream, ctx.io, "WebSocket upgrade required") catch {};
                return;
            }

            // Extract optional path query param for terminal CWD
            const term_cwd = resolveTerminalCwd(arena.allocator(), ctx.root_path, request.path);

            terminal.handleTerminalSession(ctx.io, ctx.stream, &request, term_cwd) catch |err| {
                std.debug.print("Error handling terminal session: {s}\n", .{@errorName(err)});
            };
            return;
        }

        // Terminal HTML page (accept optional ?path= query param)
        if (std.mem.eql(u8, request.path, "/__terminal__") or
            std.mem.eql(u8, request.path, "/__terminal__/") or
            std.mem.eql(u8, request.path, "/__terminal") or
            std.mem.startsWith(u8, request.path, "/__terminal__?") or
            std.mem.startsWith(u8, request.path, "/__terminal?"))
        {
            terminal_view.serveTerminalPage(ctx.io, ctx.stream) catch |err| {
                std.debug.print("Error serving terminal page: {s}\n", .{@errorName(err)});
            };
            return;
        }
    }

    // Handle editor save endpoint (POST /__edit__/save?file=path)
    if (request.method == .POST and std.mem.startsWith(u8, request.path, "/__edit__/save")) {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";
        const file_encoded = extractQueryParam(query, "file") orelse "";

        const file_path = url.decode(arena.allocator(), file_encoded) catch |err| {
            std.debug.print("Error decoding edit save path: {s}\n", .{@errorName(err)});
            http.sendBadRequest(ctx.stream, ctx.io, "Invalid URL encoding") catch {};
            return;
        };

        if (url.hasTraversal(file_path)) {
            http.sendNotFound(ctx.stream, ctx.io) catch {};
            return;
        }

        // Normalize path (remove leading /)
        const path = if (std.mem.startsWith(u8, file_path, "/"))
            file_path[1..]
        else
            file_path;

        // Read the request body (raw file content)
        const body = readRequestBody(arena.allocator(), &stream_reader, &request, request_raw) catch |err| {
            if (err == error.RequestTooLarge) {
                http.sendErrorResponse(ctx.stream, ctx.io, .payload_too_large, "Request body too large (max 10MB)") catch {};
            } else {
                http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "Failed to read request body") catch {};
            }
            return;
        };

        // Write the body to the file (overwrite)
        const file = ctx.root_dir.createFile(ctx.io, path, .{ .truncate = true }) catch |err| {
            std.debug.print("Error opening file for writing: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to open file for writing") catch {};
            return;
        };
        defer file.close(ctx.io);

        // Write content
        var write_buf_f: [4096]u8 = undefined;
        var file_writer = file.writer(ctx.io, &write_buf_f);
        file_writer.interface.writeAll(body) catch |err| {
            std.debug.print("Error writing file: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to write file") catch {};
            return;
        };
        file_writer.interface.flush() catch |err| {
            std.debug.print("Error flushing file: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to flush file") catch {};
            return;
        };

        // Return success JSON
        try http.sendResponseHeaders(ctx.stream, ctx.io, .ok, &[_]struct { []const u8, []const u8 }{
            .{ "Content-Type", "application/json" },
        });
        var write_buf_s: [1024]u8 = undefined;
        var stream_writer_s = ctx.stream.writer(ctx.io, &write_buf_s);
        try stream_writer_s.interface.writeAll("{\"success\":true}");
        try stream_writer_s.interface.flush();
        return;
    }

    // Handle editor page endpoint (GET /__edit__?file=path)
    if (request.method == .GET and
        (std.mem.eql(u8, request.path, "/__edit__") or
            std.mem.eql(u8, request.path, "/__edit__/") or
            std.mem.startsWith(u8, request.path, "/__edit__?")))
    {
        const query = if (std.mem.indexOf(u8, request.path, "?")) |qi| request.path[qi + 1 ..] else "";
        const file_encoded = extractQueryParam(query, "file") orelse "";

        const file_path = url.decode(arena.allocator(), file_encoded) catch |err| {
            std.debug.print("Error decoding edit path: {s}\n", .{@errorName(err)});
            http.sendBadRequest(ctx.stream, ctx.io, "Invalid URL encoding") catch {};
            return;
        };

        if (url.hasTraversal(file_path)) {
            http.sendNotFound(ctx.stream, ctx.io) catch {};
            return;
        }

        // Normalize path (remove leading /)
        const path = if (std.mem.startsWith(u8, file_path, "/"))
            file_path[1..]
        else
            file_path;

        // Read the file content
        const file = ctx.root_dir.openFile(ctx.io, path, .{}) catch |err| {
            std.debug.print("Error opening file for editing: {s}\n", .{@errorName(err)});
            http.sendNotFound(ctx.stream, ctx.io) catch {};
            return;
        };
        defer file.close(ctx.io);

        // Check file size
        const file_size = file.length(ctx.io) catch 0;
        if (file_size > 2 * 1024 * 1024) {
            http.sendErrorResponse(ctx.stream, ctx.io, .bad_request, "File too large for editing (max 2MB)") catch {};
            return;
        }

        // Read file content using readPositionalAll (consistent with file_server.zig)
        const content_buf = arena.allocator().alloc(u8, file_size) catch {
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to allocate memory") catch {};
            return;
        };
        var pos: usize = 0;
        while (pos < file_size) {
            const to_read = @min(4096, file_size - pos);
            const bytes_read = file.readPositionalAll(ctx.io, content_buf[pos .. pos + to_read], pos) catch |err| {
                std.debug.print("Error reading file: {s}\n", .{@errorName(err)});
                http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to read file") catch {};
                return;
            };
            if (bytes_read == 0) break;
            pos += bytes_read;
        }
        const file_content = content_buf[0..pos];

        // Serve the editor page
        editor_view.serveEditorPage(ctx.io, ctx.stream, path, file_content) catch |err| {
            std.debug.print("Error serving editor page: {s}\n", .{@errorName(err)});
            http.sendErrorResponse(ctx.stream, ctx.io, .internal_server_error, "Failed to serve editor page") catch {};
        };
        return;
    }

    // URL decode the path
    const decoded_path = url.decode(arena.allocator(), request.path) catch |err| {
        std.debug.print("Error decoding URL: {s}\n", .{@errorName(err)});
        http.sendBadRequest(ctx.stream, ctx.io, "Invalid URL encoding") catch {};
        return;
    };

    // Check for directory traversal attacks
    if (url.hasTraversal(decoded_path)) {
        http.sendNotFound(ctx.stream, ctx.io) catch {};
        return;
    }

    // Normalize path
    const path = url.normalizePath(decoded_path);
    const path_to_open = if (path.len == 0) "." else path;

    // Try to open as directory first (follow symlinks to support symlinked directories)
    if (ctx.root_dir.openDir(ctx.io, path_to_open, .{ .iterate = true, .follow_symlinks = true })) |dir| {
        defer dir.close(ctx.io);
        directory.listDirectory(ctx.io, arena.allocator(), ctx.stream, path_to_open, ctx.root_dir, ctx.enable_terminal, ctx.weather_banner) catch |err| {
            std.debug.print("Error listing directory: {s}\n", .{@errorName(err)});
        };
        return;
    } else |_| {
        // Not a directory, try as file
        file_server.serveFile(ctx.io, arena.allocator(), ctx.stream, path_to_open, ctx.root_dir, request.headers) catch |err| {
            std.debug.print("File not found: {s} ({s})\n", .{ path_to_open, @errorName(err) });
            http.sendNotFound(ctx.stream, ctx.io) catch {};
        };
    }
}

/// Read the full request body based on Content-Length.
/// Caller must pass an allocator whose lifetime covers the returned slice;
/// using an arena allocator ensures the body is freed automatically.
fn readRequestBody(
    allocator: std.mem.Allocator,
    stream_reader: anytype,
    request: *const http.Request,
    request_raw: []const u8,
) ![]const u8 {
    // Get Content-Length header
    const content_length_str = request.headers.get("Content-Length") orelse return "";
    const content_length = std.fmt.parseInt(usize, content_length_str, 10) catch return "";

    // Check body size limit to prevent DoS attacks
    if (content_length > MAX_BODY_SIZE) {
        return error.RequestTooLarge;
    }

    if (content_length == 0) return "";

    // Check if body is already in the request buffer (after headers)
    const header_end = findBodyStart(request_raw) orelse 0;
    const already_read = if (header_end > 0 and header_end < request_raw.len)
        request_raw.len - header_end
    else
        0;

    if (already_read >= content_length) {
        return request_raw[header_end..][0..content_length];
    }

    // Allocate buffer for full body using the provided allocator
    const body = try allocator.alloc(u8, content_length);
    errdefer allocator.free(body);

    // Copy what we already have
    if (already_read > 0) {
        @memcpy(body[0..already_read], request_raw[header_end..]);
    }

    // Read remaining data using buffered approach
    var pos = already_read;
    var read_buffer: [4096]u8 = undefined;

    while (pos < content_length) {
        const remaining = content_length - pos;
        const to_read = @min(read_buffer.len, remaining);

        var temp_writer = Io.Writer.fixed(read_buffer[0..to_read]);
        const n = stream_reader.interface.stream(&temp_writer, .limited(to_read)) catch |err| {
            std.debug.print("Error reading body at pos {d}: {s}\n", .{ pos, @errorName(err) });
            break;
        };

        if (n == 0) {
            std.debug.print("EOF reached at pos {d}, expected {d}\n", .{ pos, content_length });
            break;
        }

        @memcpy(body[pos .. pos + n], read_buffer[0..n]);
        pos += n;
    }

    // If we didn't read everything the stream closed early — treat as an error
    // rather than silently returning a truncated body to the upload handler.
    if (pos < content_length) {
        return error.UnexpectedEof;
    }

    return body;
}

/// Find the start of the request body (after \r\n\r\n)
fn findBodyStart(data: []const u8) ?usize {
    // Try the standard CRLF header terminator first.
    if (std.mem.indexOf(u8, data, "\r\n\r\n")) |idx| {
        return idx + 4;
    }
    // Fall back to bare LF terminator — only 2 bytes to skip, not 4.
    if (std.mem.indexOf(u8, data, "\n\n")) |idx| {
        return idx + 2;
    }
    return null;
}

/// Extract a string value from a simple JSON body by key.
/// Looks for "key":"value" pattern. Returns the value (unescaped), or null if not found.
fn extractJsonString(body: []const u8, key: []const u8) ?[]const u8 {
    // Build '"key":"' to search for
    var needle_buf: [128]u8 = undefined;
    if (key.len + 4 > needle_buf.len) return null;
    needle_buf[0] = '"';
    @memcpy(needle_buf[1 .. key.len + 1], key);
    needle_buf[key.len + 1] = '"';
    needle_buf[key.len + 2] = ':';
    needle_buf[key.len + 3] = '"';
    const needle = needle_buf[0 .. key.len + 4];

    if (std.mem.indexOf(u8, body, needle)) |start_idx| {
        const val_start = start_idx + needle.len;
        // Find the closing quote (handle escaped quotes)
        var i: usize = val_start;
        while (i < body.len) {
            if (body[i] == '\\') {
                i += 2; // skip escaped character
                continue;
            }
            if (body[i] == '"') {
                return body[val_start..i];
            }
            i += 1;
        }
    }
    return null;
}

/// Extract a string array from a JSON body by key.
/// Looks for "key":["val1","val2",...] pattern. Returns owned slice of slices (allocated from `allocator`).
fn extractJsonStringArray(allocator: std.mem.Allocator, body: []const u8, key: []const u8) ![][]const u8 {
    // Build '"key":[' to search for
    var needle_buf: [128]u8 = undefined;
    if (key.len + 4 > needle_buf.len) return error.KeyTooLong;
    needle_buf[0] = '"';
    @memcpy(needle_buf[1 .. key.len + 1], key);
    needle_buf[key.len + 1] = '"';
    needle_buf[key.len + 2] = ':';
    needle_buf[key.len + 3] = '[';
    const needle = needle_buf[0 .. key.len + 4];

    const start_idx = std.mem.indexOf(u8, body, needle) orelse return error.KeyNotFound;
    var i = start_idx + needle.len;

    var result = std.ArrayList([]const u8).initCapacity(allocator, 8) catch return error.OutOfMemory;
    errdefer {
        for (result.items) |s| allocator.free(s);
        result.deinit(allocator);
    }

    while (i < body.len) {
        // Skip whitespace and commas
        while (i < body.len and (body[i] == ' ' or body[i] == ',' or body[i] == '\t' or body[i] == '\n' or body[i] == '\r')) i += 1;
        if (i >= body.len) break;
        if (body[i] == ']') break; // end of array
        if (body[i] != '"') break; // not a string, stop

        // Parse quoted string
        i += 1; // skip opening quote
        const val_start = i;
        var unescaped = std.ArrayList(u8).initCapacity(allocator, 64) catch return error.OutOfMemory;
        errdefer unescaped.deinit(allocator);

        while (i < body.len) {
            if (body[i] == '\\') {
                i += 1;
                if (i >= body.len) break;
                switch (body[i]) {
                    '"' => try unescaped.append(allocator, '"'),
                    '\\' => try unescaped.append(allocator, '\\'),
                    '/' => try unescaped.append(allocator, '/'),
                    'n' => try unescaped.append(allocator, '\n'),
                    't' => try unescaped.append(allocator, '\t'),
                    'r' => try unescaped.append(allocator, '\r'),
                    else => try unescaped.append(allocator, body[i]),
                }
                i += 1;
            } else if (body[i] == '"') {
                i += 1; // skip closing quote
                break;
            } else {
                try unescaped.append(allocator, body[i]);
                i += 1;
            }
        }
        _ = val_start; // unused, we build unescaped
        try result.append(allocator, try unescaped.toOwnedSlice(allocator));
    }

    return try result.toOwnedSlice(allocator);
}

/// Extract a query parameter value from a query string.
/// Returns the raw (still-encoded) value, or null if not found.
fn extractQueryParam(query: []const u8, key: []const u8) ?[]const u8 {
    // Build "key=" to search for
    var key_buf: [64]u8 = undefined;
    if (key.len + 1 > key_buf.len) return null;
    @memcpy(key_buf[0..key.len], key);
    key_buf[key.len] = '=';

    const needle = key_buf[0 .. key.len + 1];

    // Try to find "key=" preceded by '&' or at start
    if (std.mem.indexOf(u8, query, needle)) |idx| {
        if (idx == 0 or query[idx - 1] == '&') {
            const val_start = idx + needle.len;
            const val_end = std.mem.indexOf(u8, query[val_start..], "&") orelse (query.len - val_start);
            return query[val_start..][0..val_end];
        }
    }
    return null;
}

/// Resolved git directory handle with cleanup info.
const ResolvedGitDir = struct {
    dir: Io.Dir,
    must_close: bool,
};

/// Resolve the git directory from request parameters.
/// Checks for `git_root_abs` (absolute path to parent git root) first,
/// then falls back to `root` or `path` parameter (relative to root_dir).
fn resolveGitDir(
    io: Io,
    allocator: std.mem.Allocator,
    root_dir: Io.Dir,
    query: []const u8,
) ResolvedGitDir {
    // Priority 1: absolute git root path (for git repos above root_dir)
    if (extractQueryParam(query, "git_root_abs")) |abs_encoded| {
        const abs_path = url.decode(allocator, abs_encoded) catch return .{ .dir = root_dir, .must_close = false };
        // Don't free abs_path — it lives in the arena allocator
        if (git.openDirAbove(io, allocator, root_dir, abs_path)) |dir| {
            return .{ .dir = dir, .must_close = true };
        } else |_| {
            std.debug.print("Failed to open git root at: {s}\n", .{abs_path});
            return .{ .dir = root_dir, .must_close = false };
        }
    }

    // Priority 2: relative path (root= or path= parameter)
    const rel_encoded = extractQueryParam(query, "root") orelse extractQueryParam(query, "path") orelse ".";
    const rel_path = url.decode(allocator, rel_encoded) catch ".";
    const safe_path = if (std.mem.startsWith(u8, rel_path, "/")) rel_path[1..] else rel_path;

    if (url.hasTraversal(safe_path)) {
        return .{ .dir = root_dir, .must_close = false };
    }

    const is_root = safe_path.len == 0 or std.mem.eql(u8, safe_path, ".");
    if (is_root) return .{ .dir = root_dir, .must_close = false };

    const dir = root_dir.openDir(io, safe_path, .{}) catch |err| {
        std.debug.print("Failed to open git dir {s}: {s}\n", .{ safe_path, @errorName(err) });
        return .{ .dir = root_dir, .must_close = false };
    };
    return .{ .dir = dir, .must_close = true };
}

/// Resolve the terminal CWD from the request path's `path` query parameter.
/// If no path is specified or it fails validation, falls back to `root_path`.
/// The returned slice is allocated from the provided allocator.
fn resolveTerminalCwd(
    allocator: std.mem.Allocator,
    root_path: []const u8,
    request_path: []const u8,
) []const u8 {
    // Extract query string from the request path
    const query_idx = std.mem.indexOf(u8, request_path, "?") orelse return root_path;
    const query = request_path[query_idx + 1 ..];

    // Extract path param using the existing helper
    const path_encoded = extractQueryParam(query, "path") orelse return root_path;

    // URL-decode the path
    const decoded = url.decode(allocator, path_encoded) catch return root_path;

    // Security: reject directory traversal
    if (url.hasTraversal(decoded)) return root_path;

    // Normalize: strip leading slash
    const rel_path = if (std.mem.startsWith(u8, decoded, "/")) decoded[1..] else decoded;
    if (rel_path.len == 0) return root_path;

    // Construct absolute path: root_path/rel_path
    const cwd = std.fmt.allocPrint(allocator, "{s}/{s}", .{ root_path, rel_path }) catch return root_path;
    return cwd;
}

test "extractJsonStringArray - basic array" {
    const allocator = std.testing.allocator;
    const body = "{\"files\":[\"src/main.zig\",\"src/handler.zig\"]}";
    const result = try extractJsonStringArray(allocator, body, "files");
    defer {
        for (result) |s| allocator.free(s);
        allocator.free(result);
    }
    try std.testing.expectEqual(@as(usize, 2), result.len);
    try std.testing.expectEqualStrings("src/main.zig", result[0]);
    try std.testing.expectEqualStrings("src/handler.zig", result[1]);
}

test "extractJsonStringArray - empty array" {
    const allocator = std.testing.allocator;
    const body = "{\"files\":[]}";
    const result = try extractJsonStringArray(allocator, body, "files");
    defer {
        for (result) |s| allocator.free(s);
        allocator.free(result);
    }
    try std.testing.expectEqual(@as(usize, 0), result.len);
}

test "extractJsonStringArray - single file" {
    const allocator = std.testing.allocator;
    const body = "{\"files\":[\"only.txt\"]}";
    const result = try extractJsonStringArray(allocator, body, "files");
    defer {
        for (result) |s| allocator.free(s);
        allocator.free(result);
    }
    try std.testing.expectEqual(@as(usize, 1), result.len);
    try std.testing.expectEqualStrings("only.txt", result[0]);
}

test "extractJsonStringArray - escaped quotes in paths" {
    const allocator = std.testing.allocator;
    const body = "{\"files\":[\"path\\\"with\\\"quotes\"]}";
    const result = try extractJsonStringArray(allocator, body, "files");
    defer {
        for (result) |s| allocator.free(s);
        allocator.free(result);
    }
    try std.testing.expectEqual(@as(usize, 1), result.len);
    try std.testing.expectEqualStrings("path\"with\"quotes", result[0]);
}

test "extractJsonStringArray - escaped backslash in paths" {
    const allocator = std.testing.allocator;
    const body = "{\"files\":[\"path\\\\with\\\\backslash\"]}";
    const result = try extractJsonStringArray(allocator, body, "files");
    defer {
        for (result) |s| allocator.free(s);
        allocator.free(result);
    }
    try std.testing.expectEqual(@as(usize, 1), result.len);
    try std.testing.expectEqualStrings("path\\with\\backslash", result[0]);
}

test "extractJsonStringArray - key not found" {
    const allocator = std.testing.allocator;
    const body = "{\"other\":[\"file.txt\"]}";
    const result = extractJsonStringArray(allocator, body, "files");
    try std.testing.expectError(error.KeyNotFound, result);
}

test "extractJsonStringArray - paths with spaces" {
    const allocator = std.testing.allocator;
    const body = "{\"files\":[\"my file.txt\",\"another file.zig\"]}";
    const result = try extractJsonStringArray(allocator, body, "files");
    defer {
        for (result) |s| allocator.free(s);
        allocator.free(result);
    }
    try std.testing.expectEqual(@as(usize, 2), result.len);
    try std.testing.expectEqualStrings("my file.txt", result[0]);
    try std.testing.expectEqualStrings("another file.zig", result[1]);
}

test "extractJsonStringArray - paths with slashes" {
    const allocator = std.testing.allocator;
    const body = "{\"files\":[\"src/path/to/file.zig\"]}";
    const result = try extractJsonStringArray(allocator, body, "files");
    defer {
        for (result) |s| allocator.free(s);
        allocator.free(result);
    }
    try std.testing.expectEqual(@as(usize, 1), result.len);
    try std.testing.expectEqualStrings("src/path/to/file.zig", result[0]);
}
