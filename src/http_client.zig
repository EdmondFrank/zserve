//! Reusable HTTP client for outbound requests to third-party APIs.
//!
//! Modeled on zserve's sibling project (nullclaw) `http_util.zig`, but adapted
//! to the `std.Io` handle this server already owns. It wraps `std.http.Client`
//! so outbound requests never leak credentials through a child process argv.

const std = @import("std");
const Io = std.Io;

pub const HttpResponse = struct {
    status_code: u16,
    /// Owned by the caller; free with `allocator.free(response.body)`.
    body: []u8,
};

/// Perform an HTTP request and return the response status and body.
///
/// `headers` is a slice of `"Name: value"` strings. `content_type` is applied
/// as a `Content-Type` header when provided. The caller owns `response.body`.
pub fn httpRequest(
    allocator: std.mem.Allocator,
    io: Io,
    method: std.http.Method,
    url: []const u8,
    body: ?[]const u8,
    headers: []const []const u8,
    content_type: ?[]const u8,
) !HttpResponse {
    var header_buf: [16]std.http.Header = undefined;
    var header_count: usize = 0;
    if (content_type) |ct| {
        header_buf[header_count] = .{ .name = "Content-Type", .value = ct };
        header_count += 1;
    }
    for (headers) |header| {
        if (header_count >= header_buf.len) return error.TooManyHeaders;
        const colon = std.mem.indexOfScalar(u8, header, ':') orelse return error.InvalidHeader;
        const name = std.mem.trim(u8, header[0..colon], " \t\r\n");
        const value = std.mem.trim(u8, header[colon + 1 ..], " \t\r\n");
        if (name.len == 0) return error.InvalidHeader;
        header_buf[header_count] = .{ .name = name, .value = value };
        header_count += 1;
    }

    var client: std.http.Client = .{ .allocator = allocator, .io = io };
    defer client.deinit();

    const uri = try std.Uri.parse(url);
    const redirect_behavior: std.http.Client.Request.RedirectBehavior =
        if (body == null) @fromBackingInt(3) else .unhandled;
    var req = try client.request(method, uri, .{
        .redirect_behavior = redirect_behavior,
        .headers = .{ .accept_encoding = .default },
        .extra_headers = header_buf[0..header_count],
    });
    defer req.deinit();

    if (body) |payload| {
        req.transfer_encoding = .{ .content_length = payload.len };
        var request_body = try req.sendBodyUnflushed(&.{});
        try request_body.writer.writeAll(payload);
        try request_body.end();
        try req.connection.?.flush();
    } else {
        try req.sendBodiless();
    }

    var redirect_buffer: [8 * 1024]u8 = undefined;
    var response = try req.receiveHead(&redirect_buffer);

    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();

    const decompress_buffer: []u8 = switch (response.head.content_encoding) {
        .identity => &.{},
        .zstd => try allocator.alloc(u8, std.compress.zstd.default_window_len),
        .deflate, .gzip => try allocator.alloc(u8, std.compress.flate.max_window_len),
        .compress => return error.UnsupportedCompressionMethod,
    };
    defer if (response.head.content_encoding != .identity) allocator.free(decompress_buffer);

    var transfer_buffer: [64]u8 = undefined;
    var decompress: std.http.Decompress = undefined;
    const reader = response.readerDecompressing(&transfer_buffer, &decompress, decompress_buffer);
    _ = reader.streamRemaining(&aw.writer) catch |err| switch (err) {
        error.ReadFailed => return response.bodyErr().?,
        else => |e| return e,
    };

    const response_body = aw.writer.buffer[0..aw.writer.end];
    return .{
        .status_code = @as(u16, @backingInt(response.head.status)),
        .body = try allocator.dupe(u8, response_body),
    };
}

/// Perform a GET request and return the response status and body.
/// The caller owns `response.body`.
pub fn httpGet(allocator: std.mem.Allocator, io: Io, url: []const u8) !HttpResponse {
    return httpRequest(allocator, io, .GET, url, null, &.{}, null);
}

/// Perform a POST request with a JSON body and return the response status and body.
/// The caller owns `response.body`.
pub fn httpPostJson(
    allocator: std.mem.Allocator,
    io: Io,
    url: []const u8,
    body: []const u8,
    headers: []const []const u8,
) !HttpResponse {
    return httpRequest(allocator, io, .POST, url, body, headers, "application/json");
}