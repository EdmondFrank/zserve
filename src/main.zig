const std = @import("std");
const Io = std.Io;

const params = @import("params.zig");
const ServerContext = @import("server_context.zig").ServerContext;
const handler = @import("handler.zig");
const ThreadPool = @import("thread_pool.zig").ThreadPool;
const weather = @import("weather.zig");

/// Wrapper function for handling connections in the thread pool
fn handleConnectionWrapper(ctx: handler.ConnectionContext) !void {
    handler.handleConnection(ctx) catch |err| {
        std.debug.print("Error handling connection: {s}\n", .{@errorName(err)});
    };
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    // Parse command line arguments
    const args = params.parseArgs(allocator, io, init.minimal.args) catch |err| {
        // Help is not really an error, just exit cleanly
        if (err == error.HelpRequested) {
            return;
        }
        return err;
    };

    // If help was shown, just exit
    if (args.show_help) {
        if (args.host_allocated) allocator.free(args.host);
        return;
    }

    defer {
        allocator.free(args.root_path);
        if (args.host_allocated) allocator.free(args.host);
        args.root_dir.close(io);
    }

    // Weather banner string (immutable, shared read-only to worker threads).
    // Freed after the thread pool is torn down so in-flight requests can always
    // reference it safely.
    var weather_banner: ?[]const u8 = null;
    defer if (weather_banner) |banner| allocator.free(banner);

    // Create server context
    var server_ctx = ServerContext.init(allocator, args.root_dir);
    defer server_ctx.deinit();

    // Initialize thread pool for concurrent connection handling
    const num_workers = std.Thread.getCpuCount() catch 4;
    var thread_pool = try ThreadPool.init(allocator, io, num_workers);
    defer thread_pool.deinit();
    std.debug.print("Thread pool initialized with {d} workers\n", .{num_workers});

    // Parse address and create listener
    const address = try Io.net.IpAddress.parseIp4(args.host, args.port);
    var server = try address.listen(io, .{ .reuse_address = true });
    defer server.deinit(io);

    // Register SIGINT/SIGTERM handlers so Ctrl+C triggers a graceful shutdown
    const SigHandler = struct {
        var ctx: *ServerContext = undefined;
        fn handle(sig: c_int) callconv(.c) void {
            std.debug.print("\nReceived signal {d}, initiating shutdown...\n", .{sig});
            ctx.requestShutdown();
        }
    };
    SigHandler.ctx = &server_ctx;
    const sig_action = std.posix.Sigaction{
        .handler = .{ .handler = @ptrCast(&SigHandler.handle) },
        .mask = std.posix.sigemptyset(),
        .flags = 0,
    };
    std.posix.sigaction(std.posix.SIG.INT, &sig_action, null);
    std.posix.sigaction(std.posix.SIG.TERM, &sig_action, null);

    std.debug.print("Server listening on http://{s}:{d}\n", .{ args.host, args.port });
    std.debug.print("Serving from root directory: {s}\n", .{args.root_path});

    // Fetch the current-location weather banner once at startup (if enabled).
    // Done after the listener is bound so a slow/failed outbound request never
    // blocks startup. On failure the banner is simply omitted.
    if (args.enable_weather) {
        weather_banner = weather.fetchWeather(allocator, io) catch null;
        if (weather_banner) |banner| {
            std.debug.print("🌤️  Weather banner: {s}\n", .{banner});
        } else {
            std.debug.print("⚠️  Weather fetch failed; banner will be omitted.\n", .{});
        }
    }

    if (args.enable_terminal) {
        std.debug.print("\n⚠️  WARNING: Web terminal is ENABLED!\n", .{});
        std.debug.print("⚠️  Anyone with access to this server can execute arbitrary commands.\n", .{});
        std.debug.print("⚠️  Terminal available at: http://{s}:{d}/__terminal__\n\n", .{ args.host, args.port });
    }

    std.debug.print("Press Ctrl+C to shutdown\n", .{});

    // Accept connections loop with poll-based timeout checking
    while (!server_ctx.isShutdownRequested()) {
        // Use poll() to check if there's a connection ready with timeout
        var poll_fds = [_]std.posix.pollfd{
            .{
                .fd = server.socket.handle,
                .events = std.posix.POLL.IN,
                .revents = 0,
            },
        };

        // Poll with 100ms timeout to check shutdown flag frequently
        _ = std.posix.poll(&poll_fds, 100) catch {
            if (server_ctx.isShutdownRequested()) break;
            continue;
        };

        // Check shutdown flag after poll
        if (server_ctx.isShutdownRequested()) break;

        // Check if there's actually a connection ready
        if (poll_fds[0].revents & std.posix.POLL.IN == 0) continue;

        const stream = server.accept(io) catch |err| {
            if (server_ctx.isShutdownRequested()) break;
            // Handle common errors
            if (err == error.WouldBlock or err == error.ConnectionAborted) continue;
            std.debug.print("Error accepting connection: {s}\n", .{@errorName(err)});
            continue;
        };

        // Create connection context for the handler
        const conn_ctx = handler.ConnectionContext{
            .allocator = allocator,
            .io = io,
            .stream = stream,
            .root_dir = args.root_dir,
            .root_path = args.root_path,
            .enable_terminal = args.enable_terminal,
            .weather_banner = weather_banner,
        };

        // Submit connection to thread pool for concurrent handling
        thread_pool.submit(handleConnectionWrapper, conn_ctx) catch |err| {
            std.debug.print("Error submitting connection to thread pool: {s}\n", .{@errorName(err)});
            stream.close(io);
        };
    }

    std.debug.print("\nShutting down...\n", .{});
}
