//! Weather banner helper.
//!
//! Fetches the latest weather for the caller's current location from wttr.in
//! (free, no API key). With no location in the URL, wttr.in auto-detects the
//! location from the requesting IP address. The `m` flag requests metric units.

const std = @import("std");
const Io = std.Io;
const http_client = @import("http_client.zig");

const WEATHER_URL = "https://wttr.in/?m&format=%l:+%t+%C+%h";

/// Fetch the latest weather for the current location.
///
/// Returns an owned banner string (e.g. `"🌤️ San Francisco: 18°C ☀️ 45%"`).
/// The caller owns the returned slice and must free it with `allocator.free`.
pub fn fetchWeather(allocator: std.mem.Allocator, io: Io) ![]u8 {
    const resp = try http_client.httpGet(allocator, io, WEATHER_URL);
    defer allocator.free(resp.body);

    if (resp.status_code != 200) return error.WeatherFetchFailed;

    const body = std.mem.trim(u8, resp.body, " \t\r\n");
    if (body.len == 0) return error.WeatherFetchFailed;

    return std.fmt.allocPrint(allocator, "🌤️ {s}", .{body});
}