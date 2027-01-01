const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;

fn expectText(screen: *terminal.Screen, expected: []const u8) !void {
    var buffer: [4096]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try screen.writeText(&out);
    try testing.expectEqualStrings(expected, out.buffered());
    screen.clear();
}

fn key(code: terminal.Key) terminal.Event {
    return .{ .key = code };
}

fn mouse(action: terminal.Mouse.Action, row: u16, column: u16) terminal.Event {
    return .{ .mouse = .{ .position = .{ .row = row, .column = column }, .action = action, .button = .left } };
}

test "a button draws its marks, and presses with keys and clicks" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 24 });
    defer screen.deinit(testing.allocator);
    var button: terminal.Button = .{};
    try testing.expectEqual(.ignored, button.handle(mouse(.press, 0, 0)));

    button.draw(screen.area(), "Save", .{});
    try expectText(&screen, "[ Save ]\n");
    button.draw(screen.area(), "Save", .{ .focused = true, .marks = .ascii });
    try expectText(&screen, "> Save <\n");
    button.draw(screen.area(), "Save", .{ .disabled = true });
    try expectText(&screen,
        \\· Save ·
        \\
    );
    try testing.expectEqual(8, terminal.Button.width("Save", .{}));

    button.draw(screen.area(), "Save", .{});
    try testing.expectEqual(.pressed, button.handle(key(.enter)));
    try testing.expectEqual(.pressed, button.handle(key(.char(' '))));
    try testing.expectEqual(.pressed, button.handle(mouse(.press, 0, 7)));
    try testing.expectEqual(.ignored, button.handle(mouse(.press, 0, 8)));
    try testing.expectEqual(.ignored, button.handle(key(.tab)));

    button.draw(screen.area().sub(.{}, .{ .rows = 1, .columns = 5 }), "Save all", .{});
    screen.clear();
    button.draw(screen.area().sub(.{}, .{ .rows = 0, .columns = 0 }), "Save", .{});
    try expectText(&screen, "\n");
}

test "a toggle changes with Space, arrows and a click" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 12 });
    defer screen.deinit(testing.allocator);
    var toggle: terminal.Toggle = .{};

    toggle.draw(screen.area(), .{});
    try expectText(&screen,
        \\██    off
        \\
    );
    try testing.expectEqual(.changed, toggle.handle(key(.char(' '))));
    toggle.draw(screen.area(), .{ .marks = .ascii });
    try expectText(&screen,
        \\[  ##] on
        \\
    );
    try testing.expectEqual(.used, toggle.handle(key(.right)));
    try testing.expectEqual(.changed, toggle.handle(key(.left)));
    toggle.draw(screen.area(), .{});
    try testing.expectEqual(.changed, toggle.handle(mouse(.press, 0, 1)));
    try testing.expectEqual(.ignored, toggle.handle(mouse(.press, 0, 10)));
    try testing.expectEqual(.ignored, toggle.handle(key(.tab)));
    toggle.draw(screen.area().sub(.{}, .{ .rows = 1, .columns = 1 }), .{});
}

test "a number stepper stays inside its limits" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 16 });
    defer screen.deinit(testing.allocator);
    var stepper: terminal.NumberStepper = .{ .value = 99, .max = 10 };
    try testing.expectEqual(10, stepper.clamped());

    stepper.draw(screen.area(), .{});
    try expectText(&screen, "[−] 10 [+]\n");
    try testing.expectEqual(.changed, stepper.handle(mouse(.press, 0, 0)));
    try testing.expectEqual(9, stepper.value);
    try testing.expectEqual(.changed, stepper.handle(mouse(.press, 0, 8)));
    try testing.expectEqual(.used, stepper.handle(key(.right)));
    try testing.expectEqual(.changed, stepper.handle(key(.home)));
    try testing.expectEqual(.changed, stepper.handle(key(.char('+'))));
    try testing.expectEqual(.changed, stepper.handle(key(.char('-'))));
    try testing.expectEqual(.changed, stepper.handle(key(.page_up)));
    try testing.expectEqual(.changed, stepper.handle(mouse(.scroll_down, 0, 4)));
    try testing.expectEqual(.ignored, stepper.handle(key(.up)));
    stepper.draw(screen.area(), .{ .marks = .ascii });
    try expectText(&screen,
        \\[-] 9 [+]
        \\
    );

    var huge: terminal.NumberStepper = .{
        .value = std.math.maxInt(i64),
        .min = std.math.minInt(i64),
        .max = std.math.maxInt(i64),
    };
    try testing.expectEqual(.used, huge.handle(key(.page_up)));
    for (0..4) |columns| huge.draw(screen.area().sub(.{}, .{ .rows = 1, .columns = @intCast(columns) }), .{});
}

test "a slider moves with keys, a drag and the wheel" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 1, .columns = 15 });
    defer screen.deinit(testing.allocator);
    var slider: terminal.Slider = .{ .value = 50 };

    slider.draw(screen.area(), .{ .unit = "%" });
    try expectText(&screen, "━━━━━●────  50%\n");
    try testing.expectEqual(.changed, slider.handle(mouse(.press, 0, 0)));
    try testing.expectEqual(0, slider.value);
    try testing.expectEqual(.changed, slider.handle(mouse(.drag, 3, 40)));
    try testing.expectEqual(100, slider.value);
    try testing.expectEqual(.used, slider.handle(mouse(.release, 3, 40)));
    try testing.expectEqual(.ignored, slider.handle(mouse(.drag, 0, 1)));
    try testing.expectEqual(.changed, slider.handle(mouse(.scroll_down, 0, 2)));
    try testing.expectEqual(99, slider.value);
    try testing.expectEqual(.changed, slider.handle(key(.page_down)));
    try testing.expectEqual(.changed, slider.handle(key(.left)));
    try testing.expectEqual(88, slider.value);
    try testing.expectEqual(.changed, slider.handle(key(.end)));
    try testing.expectEqual(.changed, slider.handle(key(.home)));
    try testing.expectEqual(.ignored, slider.handle(key(.up)));
    slider.draw(screen.area(), .{ .glyphs = .ascii, .focused = true });
    try expectText(&screen, "@----------   0\n");
}

test "a vertical slider fills from the bottom" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 5, .columns = 4 });
    defer screen.deinit(testing.allocator);
    var slider: terminal.Slider = .{ .value = 2, .max = 3, .orientation = .vertical };

    slider.draw(screen.area(), .{});
    try expectText(&screen, "│\n●\n┃\n┃\n2\n");
    try testing.expectEqual(.changed, slider.handle(mouse(.press, 3, 0)));
    try testing.expectEqual(0, slider.value);
    try testing.expectEqual(.changed, slider.handle(key(.up)));
}

test "a slider takes values that are not finite, and small spaces" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 2, .columns = 10 });
    defer screen.deinit(testing.allocator);
    var slider: terminal.Slider = .{ .value = std.math.nan(f64), .min = -1e308, .max = 1e308, .step = 0 };
    try testing.expectEqual(0, slider.fraction());
    try testing.expectEqual(.changed, slider.handle(key(.right)));

    for ([_]f64{ std.math.nan(f64), std.math.inf(f64), -std.math.inf(f64), -0.0 }) |value| {
        var odd: terminal.Slider = .{ .value = value, .max = 9 };
        for (0..4) |columns| {
            odd.draw(screen.area().sub(.{}, .{ .rows = 1, .columns = @intCast(columns) }), .{});
            _ = odd.handle(mouse(.press, 0, 0));
        }
        odd.orientation = .vertical;
        odd.draw(screen.area(), .{ .decimals = 7 });
        slider.value = value;
        slider.draw(screen.area(), .{});
        try testing.expect(slider.fraction() >= 0 and slider.fraction() <= 1);
    }
    var bad: terminal.Slider = .{ .min = 5, .max = std.math.nan(f64) };
    try testing.expectEqual(0, bad.fraction());
}

test "a dropdown opens its list, and chooses with keys and clicks" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 6, .columns = 20 });
    defer screen.deinit(testing.allocator);
    var select: terminal.Select = .{ .items = &.{ "Debug", "Safe", "發布" } };
    try testing.expectEqual(null, select.chosen());

    select.draw(screen.area(), .{});
    select.drawList(screen.area(), .{});
    try expectText(&screen,
        \\ choose ▼
        \\
        \\
        \\
        \\
        \\
        \\
    );
    try testing.expectEqual(.used, select.handle(key(.enter)));
    try testing.expectEqual(.used, select.handle(key(.down)));
    select.draw(screen.area(), .{});
    select.drawList(screen.area(), .{});
    try expectText(&screen,
        \\ choose ▼
        \\╭─────────╮
        \\│  Debug  │
        \\│› Safe   │
        \\│  發布   │
        \\╰─────────╯
        \\
    );
    try testing.expectEqual(.changed, select.handle(key(.enter)));
    try testing.expectEqualStrings("Safe", select.chosen().?);
    try testing.expectEqual(.changed, select.handle(key(.right)));
    try testing.expectEqual(2, select.selected);
    try testing.expectEqual(.ignored, select.handle(key(.down)));

    select.draw(screen.area().row(5), .{ .marks = .ascii });
    select.open();
    select.drawList(screen.area(), .{ .marks = .ascii });
    try expectText(
        &screen,
        "+----------+\n|  Debug   |\n|  Safe    |\n|> 發布    |\n+----------+\n[ 發布   v ]\n",
    );
    try testing.expectEqual(.used, select.handle(mouse(.scroll_up, 0, 0)));
    try testing.expectEqual(.changed, select.handle(mouse(.press, 1, 3)));
    try testing.expectEqual(0, select.selected);
    try testing.expect(!select.is_open);
    try testing.expectEqual(.used, select.handle(mouse(.press, 5, 1)));
    try testing.expectEqual(.used, select.handle(mouse(.press, 0, 19)));
    try testing.expect(!select.is_open);
    select.open();
    try testing.expectEqual(.ignored, select.handle(key(.tab)));
    var empty: terminal.Select = .{ .items = &.{} };
    empty.open();
    try testing.expect(!empty.is_open);
    empty.draw(screen.area().sub(.{}, .{ .rows = 1, .columns = 1 }), .{});
    screen.clear();
}

/// The controls of the sample form.
const Sample = struct {
    name_buffer: [32]u8 = undefined,
    mail_buffer: [32]u8 = undefined,
    name: terminal.TextField = undefined,
    mail: terminal.TextField = undefined,
    wrap: terminal.Toggle = .{},
    volume: terminal.Slider = .{ .value = 40 },
    retries: terminal.NumberStepper = .{ .value = 3, .max = 10 },
    mode: terminal.Select = .{ .items = &.{ "Debug", "ReleaseSafe" }, .selected = 0 },
    chosen: [2]bool = .{ false, false },
    targets: terminal.Choices = undefined,
    fields: [7]terminal.Form.Field = undefined,

    const items = [_]terminal.Choices.Item{ .{ .label = "linux" }, .{ .label = "macos" } };

    fn start(sample: *Sample) terminal.Form {
        sample.name = .init(&sample.name_buffer);
        sample.mail = .init(&sample.mail_buffer);
        sample.targets = .{ .kind = .many, .chosen = &sample.chosen };
        sample.fields = .{
            .{ .label = "Name", .control = .{ .text = .{ .field = &sample.name, .placeholder = "your name" } }, .check = .required },
            .{ .label = "Email", .control = .{ .text = .{ .field = &sample.mail } }, .check = .email },
            .{ .label = "Wrap lines", .control = .{ .toggle = &sample.wrap } },
            .{ .label = "Volume", .control = .{ .slider = &sample.volume } },
            .{ .label = "Retries", .control = .{ .number = &sample.retries } },
            .{ .label = "Mode", .control = .{ .select = &sample.mode } },
            .{ .label = "Targets", .control = .{ .choices = .{ .choices = &sample.targets, .items = &items } }, .check = .required },
        };

        return .{ .fields = &sample.fields };
    }
};

test "a form draws each control, and shows the messages of its checks" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 14, .columns = 48 });
    defer screen.deinit(testing.allocator);
    var sample: Sample = .{};
    var form = sample.start();

    form.draw(screen.area(), .{ .input_width = 24 });
    try expectText(&screen,
        \\▸ Name        [ your name            ]
        \\  Email       [                      ]
        \\  Wrap lines  ██    off
        \\  Volume      ━━━━━━━━●───────────  40
        \\  Retries     [−] 3 [+]
        \\  Mode         Debug       ▼
        \\  Targets     [ ] linux
        \\              [ ] macos
        \\
        \\  [ Submit ]  [ Cancel ]
        \\
        \\
        \\
        \\
        \\
    );
    try testing.expectEqual(.used, form.submit());
    form.draw(screen.area(), .{ .input_width = 24, .marks = .ascii });
    try expectText(&screen,
        \\> Name        [ your name            ]
        \\              ! enter a value
        \\  Email       [                      ]
        \\              ! enter an email address, such a..
        \\  Wrap lines  [##  ] off
        \\  Volume      ========O-----------  40
        \\  Retries     [-] 3 [+]
        \\  Mode        [ Debug       v ]
        \\  Targets     [ ] linux
        \\              [ ] macos
        \\              ! choose one or more
        \\
        \\  [ Submit ]  [ Cancel ]
        \\
        \\
    );
}

test "a form moves the focus, edits, checks and submits" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 14, .columns = 48 });
    defer screen.deinit(testing.allocator);
    var sample: Sample = .{};
    var form = sample.start();
    form.draw(screen.area(), .{});

    try testing.expectEqual(.used, form.handle(key(.enter)));
    try testing.expectEqualStrings("enter a value", sample.fields[0].message.?);
    try testing.expectEqual(.changed, form.handle(.{ .text = "Ann" }));
    try testing.expectEqual(null, sample.fields[0].message);
    try testing.expectEqual(.used, form.handle(key(.tab)));
    for ("a@b.au") |byte| try testing.expectEqual(.changed, form.handle(key(.char(byte))));
    try testing.expectEqual(.used, form.handle(key(.down)));
    try testing.expectEqual(.changed, form.handle(key(.char(' '))));
    try testing.expectEqual(.used, form.handle(key(.down)));
    try testing.expectEqual(.changed, form.handle(key(.right)));
    try testing.expectEqual(.used, form.handle(key(.with(.tab, .{ .shift = true }))));
    try testing.expectEqual(2, form.focus);

    // The dropdown takes Enter and Escape while open.
    form.focus = 5;
    try testing.expectEqual(.used, form.handle(key(.enter)));
    try testing.expectEqual(.used, form.handle(key(.down)));
    try testing.expectEqual(.changed, form.handle(key(.enter)));
    try testing.expectEqual(.used, form.handle(key(.enter)));
    try testing.expectEqual(.used, form.handle(key(.escape)));

    // Down leaves the choices at their last item.
    form.focus = 6;
    try testing.expectEqual(.changed, form.handle(key(.char(' '))));
    try testing.expectEqual(.used, form.handle(key(.down)));
    try testing.expectEqual(.used, form.handle(key(.down)));
    try testing.expectEqual(7, form.focus);
    try testing.expectEqual(.used, form.handle(key(.right)));
    try testing.expectEqual(.cancelled, form.handle(key(.enter)));
    try testing.expectEqual(.used, form.handle(key(.left)));
    try testing.expectEqual(.submitted, form.handle(key(.char(' '))));
    try testing.expectEqual(.cancelled, form.handle(key(.escape)));
    try testing.expectEqual(.ignored, form.handle(.resize));
}

test "a form takes clicks and the wheel" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 14, .columns = 48 });
    defer screen.deinit(testing.allocator);
    var sample: Sample = .{};
    var form = sample.start();
    form.draw(screen.area(), .{});
    const column = form.control_column;

    try testing.expectEqual(.changed, form.handle(mouse(.press, 2, column)));
    try testing.expectEqual(2, form.focus);
    try testing.expectEqual(.changed, form.handle(mouse(.press, 3, column)));
    try testing.expectEqual(0, sample.volume.value);
    try testing.expectEqual(.changed, form.handle(mouse(.drag, 3, 47)));
    try testing.expectEqual(.used, form.handle(mouse(.release, 3, 47)));
    // A label gives the focus, and does not choose.
    try testing.expectEqual(.used, form.handle(mouse(.press, 6, 1)));
    try testing.expect(!sample.chosen[0]);
    try testing.expectEqual(.changed, form.handle(mouse(.press, 7, column)));
    try testing.expect(sample.chosen[1]);
    // The buttons are on row 9.
    try testing.expectEqual(.cancelled, form.handle(mouse(.press, 9, 16)));
    try testing.expectEqual(.used, form.handle(mouse(.press, 9, 3)));
    try testing.expectEqual(0, form.focus);
    try testing.expectEqual(.ignored, form.handle(mouse(.press, 13, 0)));
}

test "a form scrolls to the focus, and takes small spaces" {
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = 4, .columns = 30 });
    defer screen.deinit(testing.allocator);
    var sample: Sample = .{};
    var form = sample.start();

    form.focus = 8;
    form.draw(screen.area(), .{});
    try expectText(&screen,
        \\  Targets     [ ] linux
        \\              [ ] macos
        \\
        \\  [ Submit ]  ▶ Cancel ◀
        \\
    );
    form.focus = 0;
    form.draw(screen.area(), .{ .cancel_label = null, .gap = 1 });
    try testing.expectEqual(0, form.first);
    screen.clear();
    _ = form.submit();
    for (0..12) |columns| {
        for (0..9) |focus| {
            form.focus = focus;
            form.draw(screen.area().sub(.{}, .{ .rows = 2, .columns = @intCast(columns) }), .{});
        }
    }
    form.draw(screen.area().sub(.{}, .{ .rows = 0, .columns = 0 }), .{});
    var none: terminal.Form = .{ .fields = &.{} };
    none.draw(screen.area(), .{});
    try testing.expectEqual(.submitted, none.handle(key(.enter)));
    screen.clear();
}

test "a field check fits its control" {
    var sample: Sample = .{};
    _ = sample.start();
    var field = sample.fields[1];
    field.check = .whole_number;
    try testing.expectEqualStrings("give a whole number", field.problem().?);
    field = sample.fields[2];
    field.check = .required;
    try testing.expectEqualStrings("switch this on", field.problem().?);
    field.check = .email;
    try testing.expectEqual(null, field.problem());
    try testing.expectEqualStrings("choose one or more", sample.fields[6].problem().?);
    sample.mode.selected = null;
    field = sample.fields[5];
    field.check = .required;
    try testing.expectEqualStrings("choose one", field.problem().?);
}
