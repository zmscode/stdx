//! A form: labelled fields, a submit button and a cancel button. Tab and a click
//! move the focus, and the form runs the checks. It does not allocate: the program
//! owns the fields and their controls.
//!
//! ```zig
//! var buffer: [64]u8 = undefined;
//! var name: stdx.Io.Terminal.TextField = .init(&buffer);
//! var wrap: stdx.Io.Terminal.Toggle = .{};
//! var fields = [_]stdx.Io.Terminal.Form.Field{
//!     .{ .label = "Name", .control = .{ .text = .{ .field = &name } }, .check = .required },
//!     .{ .label = "Wrap lines", .control = .{ .toggle = &wrap } },
//! };
//! var form: stdx.Io.Terminal.Form = .{ .fields = &fields };
//! // For each event:
//! switch (form.handle(event)) {
//!     .submitted => try saveFields(name.text(), wrap.is_on),
//!     .cancelled => return,
//!     .ignored, .used, .changed => {},
//! }
//! // In each frame:
//! form.draw(area, .{});
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");
const control_module = @import("control.zig");
const safe = @import("../text/safe.zig");
const checks = @import("checks.zig");
const TextField = @import("TextField.zig");
const Choices = @import("Choices.zig");
const Button = @import("Button.zig");
const Toggle = @import("Toggle.zig");
const Slider = @import("Slider.zig");
const NumberStepper = @import("NumberStepper.zig");
const Select = @import("Select.zig");

const Style = terminal_module.Style;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var volume: stdx.Io.Terminal.Slider = undefined;
// docs:context var password: stdx.Io.Terminal.TextField = undefined;
// docs:context var targets: stdx.Io.Terminal.Choices = undefined;
// docs:context const items = [_]stdx.Io.Terminal.Choices.Item{.{ .label = "test" }};
// docs:context var mode: stdx.Io.Terminal.Select = undefined;
// docs:context var field: stdx.Io.Terminal.Form.Field = undefined;
// docs:context var form: stdx.Io.Terminal.Form = undefined;
// docs:context var save: *const fn () anyerror!void = undefined;
// docs:context var saveFields: *const fn ([]const u8, bool) anyerror!void = undefined;

/// The type of this file.
const Form = @This();

/// The most fields of one form.
pub const fields_max = 64;

/// The fields, from the top, at most `fields_max`. The form changes the messages.
fields: []Field,
/// What has the focus: a field, then `fields.len` for submit, and then
/// `fields.len + 1` for cancel.
focus: usize = 0,
/// The first field that the view shows. `draw` moves it.
first: usize = 0,
/// The button that submits.
submit_button: Button = .{},
/// The button that cancels.
cancel_button: Button = .{},
/// Where the last `draw` wrote each field, in cells of the screen.
places: [fields_max]?Region.Rect = @splat(null),
/// The first column of the controls in the last `draw`, in cells of the screen.
control_column: u16 = 0,

/// The control of a field. Each one points to a value of the program, which the
/// program reads after `.submitted`.
///
/// ```zig
/// const control: stdx.Io.Terminal.Form.Control = .{ .slider = &volume };
/// ```
pub const Control = union(enum) {
    /// One line of text.
    text: Text,
    /// Check boxes or radio buttons.
    choices: Many,
    /// An on and off switch.
    toggle: *Toggle,
    /// A number on a horizontal track.
    slider: *Slider,
    /// A whole number with two buttons.
    number: *NumberStepper,
    /// A dropdown.
    select: *Select,

    /// A text field and how it shows.
    ///
    /// ```zig
    /// const text: stdx.Io.Terminal.Form.Control.Text = .{ .field = &password, .mask = "•" };
    /// ```
    pub const Text = struct {
        /// The field.
        field: *TextField,
        /// Shows while the field is empty.
        placeholder: []const u8 = "",
        /// Shows in place of each character. See `TextField.DrawOptions.mask`.
        mask: ?[]const u8 = null,
    };

    /// Choices and their items.
    ///
    /// ```zig
    /// const many: stdx.Io.Terminal.Form.Control.Many = .{ .choices = &targets, .items = &items };
    /// ```
    pub const Many = struct {
        /// The choices.
        choices: *Choices,
        /// The items.
        items: []const Choices.Item,
    };
};

/// What a field must pass when the user submits.
///
/// ```zig
/// const check: stdx.Io.Terminal.Form.Check = .email;
/// ```
pub const Check = enum {
    /// Each value passes.
    none,
    /// A text is not empty, a choice is made, or a switch is on. A slider and a
    /// number always pass.
    required,
    /// A text field holds an email address. Other controls pass.
    email,
    /// A text field holds a whole number. Other controls pass.
    whole_number,
};

/// One labelled control.
///
/// ```zig
/// const field: stdx.Io.Terminal.Form.Field = .{ .label = "Mode", .control = .{ .select = &mode } };
/// ```
pub const Field = struct {
    /// The name, at the left of the control.
    label: []const u8,
    /// The control.
    control: Control,
    /// What the value must pass.
    check: Check = .none,
    /// Shows below the field, or `null`. `submit` sets it from `check`. For a
    /// check of your own, set it after `.submitted`. A change of the value
    /// checks again.
    message: ?[]const u8 = null,

    /// Gives the message of `check` for the value now.
    ///
    /// ```zig
    /// field.message = field.problem();
    /// ```
    ///
    /// Returns the message, or `null` when the value passes.
    pub fn problem(
        /// The field.
        field: Field,
    ) ?[]const u8 {
        switch (field.check) {
            .none => return null,
            .required => return requiredProblem(field.control),
            .email, .whole_number => {},
        }
        const text = switch (field.control) {
            .text => |text| text.field.text(),
            .choices, .toggle, .slider, .number, .select => return null,
        };

        return if (field.check == .email) checks.email(text) else checks.wholeNumber(text);
    }
};

/// Gives the message of `.required` for a control.
fn requiredProblem(
    /// The control.
    control: Control,
) ?[]const u8 {
    switch (control) {
        .text => |text| return checks.required(text.field.text()),
        .choices => |many| {
            const any = std.mem.findScalar(bool, many.choices.chosen, true) != null;

            return if (any) null else "choose one or more";
        },
        .toggle => |toggle| return if (toggle.is_on) null else "switch this on",
        .select => |select| return if (select.selected != null) null else "choose one",
        .slider, .number => return null,
    }
}

/// What an event did to a form.
///
/// ```zig
/// if (form.handle(event) == .submitted) try save();
/// ```
pub const Result = enum {
    /// The event is not for the form.
    ignored,
    /// The form took the event.
    used,
    /// A value changed.
    changed,
    /// The user submitted, and each check passed.
    submitted,
    /// The user cancelled, with Escape or the button.
    cancelled,
};

/// The characters of a form and its controls. Each set shows with no colour.
///
/// ```zig
/// form.draw(area, .{ .marks = .ascii });
/// ```
pub const Marks = struct {
    /// Before the label of the field with the focus.
    focus: []const u8 = "▸ ",
    /// Before a message.
    problem: []const u8 = "✗ ",
    /// At the end of a message that does not fit.
    cut: []const u8 = "…",
    /// Before the text of a text field.
    text_left: []const u8 = "[ ",
    /// After the text of a text field.
    text_right: []const u8 = " ]",
    /// The check boxes and radio buttons.
    choices: Choices.Marks = .{ .cursor = "" },
    /// The switches.
    toggle: Toggle.Marks = .{},
    /// The sliders.
    slider: Slider.Glyphs = .{},
    /// The number steppers.
    number: NumberStepper.Marks = .{},
    /// The dropdowns.
    select: Select.Marks = .{},
    /// The buttons.
    button: Button.Marks = .{},

    /// ASCII only.
    pub const ascii: Marks = .{
        .focus = "> ",
        .problem = "! ",
        .cut = "..",
        .choices = .{ .picked = "(*) ", .cursor = "" },
        .toggle = .ascii,
        .slider = .ascii,
        .number = .ascii,
        .select = .ascii,
        .button = .ascii,
    };
};

/// How `draw` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.Form.Options = .{ .cancel_label = null, .submit_label = "Save" };
/// ```
pub const Options = struct {
    /// The text of the submit button.
    submit_label: []const u8 = "Submit",
    /// The text of the cancel button, or `null` for no button. Escape still
    /// cancels.
    cancel_label: ?[]const u8 = "Cancel",
    /// The cells of a text field and a slider.
    input_width: u16 = 32,
    /// The most rows of one set of choices.
    choices_rows: u16 = 6,
    /// The empty rows between two fields.
    gap: u16 = 0,
    /// How a label looks.
    label_style: Style = .{},
    /// How the label and the mark of the focus look.
    focus_style: Style = .{ .bold = true, .foreground = .{ .basic = .cyan } },
    /// How a message looks.
    message_style: Style = .{ .foreground = .{ .basic = .red } },
    /// How the characters around a text field look.
    frame_style: Style = .{ .dim = true },
    /// The characters.
    marks: Marks = .{},
};

/// Where the parts of one frame go.
const Frame = struct {
    /// The space of the form.
    area: Region,
    /// How it looks.
    options: Options,
    /// The first column of the controls.
    column: u16,
};

/// Writes the fields that fit, and the buttons below the last one. The view moves
/// to show the focus. The open list of a dropdown goes over the rest.
///
/// ```zig
/// form.draw(area, .{ .submit_label = "Save" });
/// ```
pub fn draw(
    /// The form.
    form: *Form,
    /// Where it goes.
    area: Region,
    /// How it looks.
    options: Options,
) void {
    std.debug.assert(form.fields.len <= fields_max);
    @memset(&form.places, null);
    form.submit_button.place = null;
    form.cancel_button.place = null;
    form.focus = @min(form.focus, form.fields.len + 1);
    var widest: usize = 0;
    for (form.fields) |field| widest = @max(widest, safe.safeWidth(field.label));
    const indent = safe.safeWidth(options.marks.focus);
    const label_width = @min(widest, area.columns / 2);
    const frame: Frame = .{
        .area = area,
        .options = options,
        .column = @intCast(@min(indent + label_width + 2, area.columns)),
    };
    form.control_column = area.position.column +| frame.column;
    form.scroll(area.rows, options);

    var row: u16 = 0;
    for (form.first..form.fields.len) |index| {
        if (row >= area.rows) break;
        const height = rowsOf(form.fields[index], options);
        const part = area.sub(.{ .row = row }, .{ .rows = height, .columns = area.columns });
        form.places[index] = part.rect();
        form.drawField(frame, part, index);
        row +|= height +| options.gap;
    }
    form.drawButtons(frame, row +| (1 -| options.gap));
    form.drawList(area, options);
}

/// Writes the open list of the dropdown with the focus.
fn drawList(
    /// The form.
    form: *Form,
    /// The space for the list.
    area: Region,
    /// How it looks.
    options: Options,
) void {
    const select = form.openSelect() orelse return;
    select.drawList(area, .{ .marks = options.marks.select });
}

/// Gives the dropdown with the focus when its list is open.
fn openSelect(
    /// The form.
    form: *const Form,
) ?*Select {
    if (form.focus >= form.fields.len) return null;

    return switch (form.fields[form.focus].control) {
        .select => |select| if (select.is_open) select else null,
        .text, .choices, .toggle, .slider, .number => null,
    };
}

/// Gives the rows of one field, with its message.
fn rowsOf(
    /// The field.
    field: Field,
    /// How it looks.
    options: Options,
) u16 {
    const control_rows: u16 = switch (field.control) {
        .choices => |many| @intCast(std.math.clamp(many.items.len, 1, @max(options.choices_rows, 1))),
        .text, .toggle, .slider, .number, .select => 1,
    };

    return control_rows +| @intFromBool(field.message != null);
}

/// Moves `first` so that the focus is in the view.
fn scroll(
    /// The form.
    form: *Form,
    /// The rows of the view.
    rows: u16,
    /// How it looks.
    options: Options,
) void {
    const count = form.fields.len;
    form.first = @min(form.first, form.focus, count -| 1);
    const end = @min(form.focus + 1, count);
    // The buttons take a blank row and their own.
    const extra: usize = if (form.focus >= count) 2 else 0;
    var used: usize = extra;
    for (form.fields[form.first..end]) |field| used += rowsOf(field, options) + options.gap;
    for (form.first..count) |index| {
        if (used <= rows or index >= form.focus) break;
        used -= rowsOf(form.fields[index], options) + options.gap;
        form.first = index + 1;
    }
    // All of it fits again: show it from the top.
    var all: usize = 2;
    for (form.fields) |field| all += rowsOf(field, options) + options.gap;
    if (all <= rows) form.first = 0;
}

/// Writes one field: the mark of the focus, the label, the control and the message.
fn drawField(
    /// The form.
    form: *Form,
    /// The frame.
    frame: Frame,
    /// The rows of the field.
    part: Region,
    /// Which field.
    index: usize,
) void {
    const field = form.fields[index];
    const options = frame.options;
    const focused = index == form.focus;
    const width = part.columns -| frame.column;
    const control_rows = rowsOf(field, options) - @intFromBool(field.message != null);
    const inside = part.sub(.{ .column = frame.column }, .{ .rows = control_rows, .columns = width });
    // The mark goes to the highlighted item of a set of choices.
    var mark_row: u16 = 0;
    switch (field.control) {
        .text => |text| drawText(frame, inside, text, focused),
        .choices => |many| {
            many.choices.draw(inside, many.items, .{
                .marks = options.marks.choices,
                .selected_style = if (focused) options.focus_style else .{},
            });
            mark_row = @intCast(@min(many.choices.list.selected -| many.choices.list.offset, inside.rows));
        },
        .toggle => |toggle| toggle.draw(inside, .{ .focused = focused, .marks = options.marks.toggle }),
        .slider => |slider| {
            const size: terminal_module.Size = .{ .rows = 1, .columns = options.input_width };
            slider.draw(inside.sub(.{}, size), .{ .focused = focused, .glyphs = options.marks.slider });
        },
        .number => |number| number.draw(inside, .{ .focused = focused, .marks = options.marks.number }),
        .select => |select| select.draw(inside, .{ .focused = focused, .marks = options.marks.select }),
    }

    const style = if (focused) options.focus_style else options.label_style;
    const line = part.row(mark_row);
    if (focused) _ = control_module.put(line, 0, options.marks.focus, style);
    const indent: u16 = @intCast(@min(safe.safeWidth(options.marks.focus), part.columns));
    const label = line.sub(.{}, .{ .rows = 1, .columns = frame.column -| 2 });
    _ = control_module.put(label, indent, field.label, style);

    const message = field.message orelse return;
    // A field that the view cuts has no room for its message.
    const below = part.row(control_rows);
    const column = control_module.put(below, frame.column, options.marks.problem, options.message_style);
    var buffer: [safe.line_len_max]u8 = undefined;
    const cut: safe.TruncateOptions = .{ .mark = options.marks.cut };
    const short = safe.truncate(&buffer, message, below.columns -| column, cut);
    _ = control_module.put(below, column, short, options.message_style);
}

/// Writes a text field between its two characters.
fn drawText(
    /// The frame.
    frame: Frame,
    /// The space of the control.
    inside: Region,
    /// The field.
    text: Control.Text,
    /// `true` with the focus.
    focused: bool,
) void {
    const options = frame.options;
    const marks = options.marks;
    const line = inside.sub(.{}, .{ .rows = 1, .columns = options.input_width });
    const left: u16 = @intCast(@min(safe.safeWidth(marks.text_left), line.columns));
    const right: u16 = @intCast(@min(safe.safeWidth(marks.text_right), line.columns - left));
    const style = if (focused) options.focus_style else options.frame_style;
    _ = control_module.put(line, 0, marks.text_left, style);
    _ = control_module.put(line, line.columns - right, marks.text_right, style);
    text.field.draw(line.sub(.{ .column = left }, .{ .rows = 1, .columns = line.columns - left - right }), .{
        .placeholder = text.placeholder,
        .mask = text.mask,
        .focused = focused,
    });
}

/// Writes the submit and cancel buttons on one row.
fn drawButtons(
    /// The form.
    form: *Form,
    /// The frame.
    frame: Frame,
    /// The row.
    row: u16,
) void {
    const options = frame.options;
    const indent: u16 = @intCast(@min(safe.safeWidth(options.marks.focus), frame.area.columns));
    const line = frame.area.row(row).sub(.{ .column = indent }, .{ .rows = 1, .columns = frame.area.columns });
    if (line.rows == 0) return;
    form.submit_button.draw(line, options.submit_label, .{
        .focused = form.focus == form.fields.len,
        .marks = options.marks.button,
    });
    const label = options.cancel_label orelse {
        form.cancel_button.place = null;
        return;
    };
    const column = Button.width(options.submit_label, options.marks.button) +| 2;
    form.cancel_button.draw(line.sub(.{ .column = column }, .{ .rows = 1, .columns = line.columns }), label, .{
        .focused = form.focus == form.fields.len + 1,
        .marks = options.marks.button,
    });
}

/// Runs each check, and sets the messages. The first field with a problem gets
/// the focus. Enter calls it.
///
/// ```zig
/// if (form.submit() == .submitted) try save();
/// ```
///
/// Returns `.submitted` when each check passes, and `.used` when one does not.
pub fn submit(
    /// The form.
    form: *Form,
) Result {
    var is_good = true;
    for (form.fields, 0..) |*field, index| {
        field.message = field.problem();
        if (field.message == null or !is_good) continue;
        is_good = false;
        form.focus = index;
    }

    return if (is_good) .submitted else .used;
}

/// Moves with Tab, Shift-Tab, and with Up and Down where the control does not
/// need them. Enter submits, but opens a dropdown and presses a button. Escape
/// cancels. A click gives the focus, and then goes to the control.
///
/// ```zig
/// const result = form.handle(event);
/// ```
///
/// Returns what the event did.
pub fn handle(
    /// The form.
    form: *Form,
    /// The event.
    event: input_parser.Event,
) Result {
    form.focus = @min(form.focus, form.fields.len + 1);
    if (form.openSelect() != null) {
        const result = form.forward(event);
        if (result != .ignored) return result;
    }
    switch (event) {
        .key => |key| return form.handleKey(key),
        .mouse => |mouse| return form.handleMouse(mouse),
        .text => return form.forward(event),
        .resize, .focus, .colour_scheme, .unknown, .wake => return .ignored,
    }
}

/// Gives an event to the control with the focus. A changed value is checked again
/// when it has a message. Returns what the control did.
fn forward(
    /// The form.
    form: *Form,
    /// The event.
    event: input_parser.Event,
) Result {
    if (form.focus >= form.fields.len) return .ignored;
    const field = &form.fields[form.focus];
    const result: control_module.Result = switch (field.control) {
        .text => |text| handleText(text.field, event),
        .choices => |many| handleChoices(many, event),
        .toggle => |toggle| toggle.handle(event),
        .slider => |slider| slider.handle(event),
        .number => |number| number.handle(event),
        .select => |select| select.handle(event),
    };
    switch (result) {
        .ignored => return .ignored,
        .used => return .used,
        .changed => {
            if (field.message != null) field.message = field.problem();

            return .changed;
        },
    }
}

/// Gives an event to a text field. Returns what the field did.
fn handleText(
    /// The field.
    field: *TextField,
    /// The event.
    event: input_parser.Event,
) control_module.Result {
    const before = field.len;
    switch (event) {
        .key => |key| if (!field.handle(key)) return .ignored,
        .text => |text| field.insert(text),
        .mouse, .resize, .focus, .colour_scheme, .unknown, .wake => return .ignored,
    }

    return if (field.len != before) .changed else .used;
}

/// Gives a key to a set of choices. Up at the first item and Down at the last one
/// stay free, so that the focus can move on. Returns what the choices did.
fn handleChoices(
    /// The choices and items.
    many: Control.Many,
    /// The event.
    event: input_parser.Event,
) control_module.Result {
    const key = switch (event) {
        .key => |key| key,
        .mouse, .resize, .focus, .colour_scheme, .text, .unknown, .wake => return .ignored,
    };
    const at = many.choices.list.selected;
    if (key.is(.up) and at == 0) return .ignored;
    if (key.is(.down) and at + 1 >= many.items.len) return .ignored;
    if (key.is(.enter)) return .ignored;
    switch (many.choices.handle(key, many.items)) {
        .ignored, .accept => return .ignored,
        .handled => return if (key.is(.char(' '))) .changed else .used,
    }
}

/// Moves the focus by `by` places, around the ends.
fn step(
    /// The form.
    form: *Form,
    /// The places forward, less than the number of places.
    by: usize,
    /// `true` when there is a cancel button.
    has_cancel: bool,
) Result {
    const count = form.fields.len + 1 + @intFromBool(has_cancel);
    form.focus = (form.focus + by) % count;

    return .used;
}

/// Does the part of `handle` for a key. Returns what the key did.
fn handleKey(
    /// The form.
    form: *Form,
    /// The key.
    key: input_parser.Key,
) Result {
    // Before the first draw, each form has a cancel button.
    const drawn = form.submit_button.place != null;
    const has_cancel = !drawn or form.cancel_button.place != null;
    const last: usize = form.fields.len + @intFromBool(has_cancel);
    if (key.code == .escape) return .cancelled;
    if (key.code == .tab) return form.step(if (key.mods.shift) last else 1, has_cancel);
    const result = form.forward(.{ .key = key });
    if (result != .ignored) return result;
    if (!control_module.isPlain(key)) return .ignored;
    const on_cancel = form.focus == form.fields.len + 1;
    if (key.is(.enter)) return if (on_cancel) .cancelled else form.submit();
    if (form.focus >= form.fields.len) {
        if (key.is(.char(' '))) return if (on_cancel) .cancelled else form.submit();
        if (key.is(.left)) return form.step(last, has_cancel);
        if (key.is(.right)) return form.step(1, has_cancel);
    }
    if (key.is(.up)) return form.step(last, has_cancel);
    if (key.is(.down)) return form.step(1, has_cancel);

    return .ignored;
}

/// Does the part of `handle` for the mouse. Returns what the event did.
fn handleMouse(
    /// The form.
    form: *Form,
    /// The event.
    mouse: input_parser.Mouse,
) Result {
    switch (mouse.action) {
        // A drag of a slider stays with the focus.
        .drag, .release => return form.forward(.{ .mouse = mouse }),
        .move => return .ignored,
        .press, .scroll_up, .scroll_down => {},
    }
    if (control_module.isClick(form.submit_button.place, mouse)) {
        form.focus = form.fields.len;

        return form.submit();
    }
    if (control_module.isClick(form.cancel_button.place, mouse)) return .cancelled;
    for (form.places[0..form.fields.len], 0..) |place, index| {
        if (!control_module.contains(place, mouse)) continue;
        if (mouse.action == .press) form.focus = index;
        if (form.focus != index) return .ignored;

        return form.handleFieldMouse(index, mouse);
    }

    return .ignored;
}

/// Gives the mouse to the control of a field. A click on a check box or a radio
/// button chooses it.
fn handleFieldMouse(
    /// The form.
    form: *Form,
    /// The field with the pointer, which has the focus.
    index: usize,
    /// The event.
    mouse: input_parser.Mouse,
) Result {
    const result = form.forward(.{ .mouse = mouse });
    const many = switch (form.fields[index].control) {
        .choices => |many| many,
        .text, .toggle, .slider, .number, .select => return if (result == .ignored) .used else result,
    };
    const rect = form.places[index].?;
    const row: usize = @intCast(mouse.position.row - rect.origin.y);
    // A click on the label gives the focus only.
    if (mouse.position.column < form.control_column) return .used;
    const item = many.choices.list.at(row, many.items.len) orelse return .used;
    if (mouse.action != .press or mouse.button != .left) return .used;
    many.choices.list.select(item, many.items.len);
    many.choices.toggle(item, many.items);
    const field = &form.fields[index];
    if (field.message != null) field.message = field.problem();

    return .changed;
}
