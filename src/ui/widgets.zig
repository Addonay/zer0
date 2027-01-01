//! Widgets composed from the basic ones: menus, pickers, tables, trees and so
//! on. `View` exposes every function here as a method.
//!
//! What a widget only needs for itself, such as whether a menu is open, the
//! library keeps. What the app cares about, such as the chosen row, the app
//! passes in and hears about through an action.
const std = @import("std");
const core = @import("../core/root.zig");
const descriptor = @import("descriptor.zig");
const ids = @import("ids.zig");
const payload = @import("payload.zig");
const props = @import("props.zig");
const semantics = @import("semantics.zig");
const utils = @import("../utils/root.zig");
const view = @import("view.zig");
const widget = @import("widget.zig");

const Rgba = core.color.Rgba;
const Insets = core.geometry.Insets;
const Input = view.Input;
const Handler = payload.Handler;

/// A calendar day.
pub const Date = struct {
    year: i32,
    /// 1 to 12.
    month: u8,
    day: u8,

    pub fn eql(a: Date, b: Date) bool {
        return a.year == b.year and a.month == b.month and a.day == b.day;
    }

    pub fn order(a: Date, b: Date) std.math.Order {
        return std.math.order(a.toDays(), b.toDays());
    }

    /// Days since 1970-01-01.
    pub fn toDays(d: Date) i64 {
        const y: i64 = @as(i64, d.year) - @intFromBool(d.month <= 2);
        const era = @divFloor(y, 400);
        const yoe = y - era * 400;
        const m: i64 = d.month;
        const doy = @divFloor(153 * (if (m > 2) m - 3 else m + 9) + 2, 5) + d.day - 1;
        const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
        return era * 146097 + doe - 719468;
    }

    pub fn fromDays(days: i64) Date {
        const z = days + 719468;
        const era = @divFloor(z, 146097);
        const doe = z - era * 146097;
        const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
        const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
        const mp = @divFloor(5 * doy + 2, 153);
        const m = if (mp < 10) mp + 3 else mp - 9;
        return .{
            .year = @intCast(yoe + era * 400 + @intFromBool(m <= 2)),
            .month = @intCast(m),
            .day = @intCast(doy - @divFloor(153 * mp + 2, 5) + 1),
        };
    }

    pub fn addDays(d: Date, n: i64) Date {
        return fromDays(d.toDays() + n);
    }

    /// 0 is Monday.
    pub fn weekday(d: Date) u8 {
        return @intCast(@mod(d.toDays() + 3, 7));
    }

    pub fn daysInMonth(year: i32, month: u8) u8 {
        const next: Date = if (month == 12) .{ .year = year + 1, .month = 1, .day = 1 } else .{ .year = year, .month = month + 1, .day = 1 };
        return @intCast(next.toDays() - (Date{ .year = year, .month = month, .day = 1 }).toDays());
    }

    /// The day a clock reading in UTC falls on, moved by `offset_minutes`.
    pub fn fromUnix(seconds: i64, offset_minutes: i32) Date {
        return fromDays(@divFloor(seconds + @as(i64, offset_minutes) * 60, 86400));
    }

    /// "2026-03-09".
    pub fn format(d: Date, w: *std.Io.Writer) std.Io.Writer.Error!void {
        const year: u32 = @intCast(std.math.clamp(d.year, 0, 9999));
        try w.print("{d:0>4}-{d:0>2}-{d:0>2}", .{ year, d.month, d.day });
    }
};

pub const month_names = [12][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };
const weekday_names = [7][]const u8{ "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" };

/// Options of `View.popover`.
pub const PopoverOptions = struct {
    /// The side of the control it opens on, if there is room.
    side: @import("floating.zig").Side = .bottom,
    /// Which edge it lines up with.
    alignment: @import("floating.zig").Alignment = .start,
    /// Distance from the control.
    gap: u8 = 4,
    /// At least as wide as what it opens from.
    match_width: bool = false,
    /// Move focus into it when it opens.
    takes_focus: bool = true,
    /// What screen readers call it.
    accessible_name: []const u8 = "",
    /// The box around it: size, spacing, colours.
    container: view.ContainerOptions = .{ .padding = .all(12), .gap = 8 },
};

/// Options of `View.menu`.
pub const MenuOptions = struct {
    /// The words on the button.
    label: []const u8 = "",
    /// Shown instead of a label.
    glyph: ?widget.Glyph = null,
    /// Needed when it shows only a mark.
    accessible_name: ?[]const u8 = null,
    /// A small arrow after the label.
    chevron: bool = true,
    /// How much the button stands out.
    variant: props.ButtonVariant = .quiet,
    /// Off, it is greyed out and cannot be used.
    enabled: Input(bool) = .val(true),
    height: f32 = 34,
    /// Which edge of the button the list lines up with.
    alignment: @import("floating.zig").Alignment = .start,
    /// Width of the list that opens.
    min_width: f32 = 200,
};

/// Options of `View.list`.
pub const ListOptions = struct {
    /// The box around it: size, spacing, colours.
    container: view.ContainerOptions = .{ .gap = 2 },
    /// What screen readers call it.
    accessible_name: []const u8 = "",
    /// Rows are chosen with Ctrl and Shift too, and Ctrl+A chooses all.
    multi_select: bool = false,
};

/// Options of `View.listItem`.
pub fn ListItemOptions(comptime Action: type) type {
    return struct {
        /// The words of the row.
        label: []const u8,
        /// Smaller text after the label, such as a size or a date.
        detail: []const u8 = "",
        /// A mark before them.
        glyph: ?widget.Glyph = null,
        /// Its place in the list, which `select` sends.
        index: usize = 0,
        /// Whether it is chosen.
        selected: bool = false,
        /// Off, it is greyed out and cannot be used.
        enabled: bool = true,
        /// The row was chosen. Ctrl and Shift say how, see `Selection`.
        select: ?Handler(Action, SelectEvent) = null,
        /// Enter, or a click.
        activate: ?Action = null,
        /// Sent for a right click.
        secondary_activate: ?Action = null,
    };
}

/// Options of `View.menuItem`.
pub fn MenuItemOptions(comptime Action: type) type {
    return struct {
        /// What it does.
        label: []const u8,
        /// Shown at the right, such as "Ctrl+S". It does not bind the key.
        shortcut: []const u8 = "",
        /// A mark before it.
        glyph: ?widget.Glyph = null,
        /// Set for items that turn something on and off.
        checked: ?bool = null,
        /// Off, it is greyed out and cannot be used.
        enabled: bool = true,
        /// Drawn in red, for what destroys something.
        danger: bool = false,
        /// Leave the menu open, for items people flip several of.
        keep_open: bool = false,
        /// Sent when it is chosen.
        activate: ?Action = null,
    };
}

/// Options of `View.select`.
pub fn SelectOptions(comptime Action: type) type {
    return struct {
        /// What there is to choose from.
        options: []const []const u8,
        /// The position of the chosen one. Null shows the placeholder.
        selected: ?usize = null,
        /// Shown while nothing is chosen.
        placeholder: []const u8 = "Select",
        /// What screen readers call it.
        accessible_name: ?[]const u8 = null,
        /// Off, it is greyed out and cannot be used.
        enabled: Input(bool) = .val(true),
        width: ?props.Length = .{ .px = 200 },
        height: f32 = 36,
        flex_grow: f32 = 0,
        margin: ?Insets = null,
        /// `.change = .to(.country)` sends the position of the chosen option.
        change: ?Handler(Action, usize) = null,
    };
}

/// Options of `View.autocomplete`.
pub fn AutocompleteOptions(comptime Action: type) type {
    return struct {
        /// What to offer for the text typed so far. The app filters: it gets
        /// each edit through `change`.
        options: []const []const u8,
        /// The text in the field, as `change` last sent it.
        value: ?[]const u8 = null,
        /// The option chosen last, ticked in the list. Up and Down mark
        /// another for Enter without choosing it.
        selected: ?usize = null,
        /// Shown while it is empty.
        placeholder: []const u8 = "",
        /// What screen readers call it.
        accessible_name: ?[]const u8 = null,
        /// Off, it is greyed out and cannot be used.
        enabled: Input(bool) = .val(true),
        width: ?props.Length = .{ .px = 240 },
        height: ?props.Length = .{ .px = 36 },
        /// The text was edited. It is borrowed: copy it.
        change: ?Handler(Action, []const u8) = null,
        /// An option was chosen, by its position in `options`.
        choose: ?Handler(Action, usize) = null,
        /// Enter while no list is open.
        submit: ?Action = null,
    };
}

/// Options of `View.disclosure`.
pub const DisclosureOptions = struct {
    /// The words to press.
    title: []const u8,
    /// Whether it is open the first time it is shown.
    initially_open: bool = false,
    /// Off, it is greyed out and cannot be used.
    enabled: bool = true,
    /// The box around what opens.
    container: view.ContainerOptions = .{ .padding = .{ .left = 24, .top = 4, .bottom = 8, .right = 0 }, .gap = 8 },
};

/// Options of `View.split`.
pub const SplitOptions = struct {
    /// Which way the panes sit beside each other.
    axis: enum { horizontal, vertical } = .horizontal,
    /// Size of the first pane until the user moves the divider.
    initial: f32 = 240,
    /// How small each pane can be made.
    min_first: f32 = 80,
    min_second: f32 = 80,
    /// What screen readers call the divider.
    accessible_name: []const u8 = "Resize",
    /// The box around it: size, spacing, colours.
    container: view.ContainerOptions = .{ .flex_grow = 1, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } },
};

/// Options of `View.segmented`.
pub fn SegmentedOptions(comptime Action: type) type {
    return struct {
        /// The words on each segment.
        options: []const []const u8,
        /// The position of the chosen one.
        selected: usize = 0,
        /// What screen readers call it.
        accessible_name: []const u8 = "",
        /// Off, it is greyed out and cannot be used.
        enabled: bool = true,
        height: f32 = 34,
        /// Sends the position of the one chosen.
        change: ?Handler(Action, usize) = null,
    };
}

/// Options of `View.searchField`.
pub fn SearchOptions(comptime Action: type) type {
    return struct {
        /// Shown while it is empty.
        placeholder: []const u8 = "Search",
        /// The current query. Pass it to show the button that clears it.
        value: ?[]const u8 = null,
        /// What screen readers call it.
        accessible_name: ?[]const u8 = null,
        width: ?props.Length = .{ .px = 240 },
        flex_grow: f32 = 0,
        /// The text was edited. It is borrowed: copy it.
        change: ?Handler(Action, []const u8) = null,
        /// Sent by Enter.
        submit: ?Action = null,
        /// Sent by Escape and by the button that clears it.
        cancel: ?Action = null,
    };
}

/// Options of `View.numberField`.
pub fn NumberFieldOptions(comptime Action: type) type {
    return struct {
        /// The number shown.
        value: f64 = 0,
        /// The ends it is kept between.
        min: f64 = -1e9,
        max: f64 = 1e9,
        /// How far the arrow keys and the buttons go.
        step: f64 = 1,
        /// What screen readers call it.
        accessible_name: []const u8 = "",
        /// Off, it is greyed out and cannot be used.
        enabled: bool = true,
        width: ?props.Length = .{ .px = 132 },
        /// Sends the number, kept within `min` and `max`.
        change: ?Handler(Action, f64) = null,
        /// Sent by Enter.
        submit: ?Action = null,
    };
}

/// Options of `View.link`.
pub fn LinkOptions(comptime Action: type) type {
    return struct {
        /// Opened with the user's browser (or the file's application) when the
        /// link is activated, before `activate` runs. It is also the link's
        /// tooltip and description, as in GTK; a later `tip` replaces it.
        url: ?[]const u8 = null,
        /// Sent when it is followed.
        activate: ?Action = null,
        /// In logical pixels.
        font_size: ?f32 = null,
        /// Off, it is greyed out and cannot be used.
        enabled: bool = true,
        margin: ?Insets = null,
    };
}

/// Options of `View.confirm`.
pub fn ConfirmOptions(comptime Action: type) type {
    return struct {
        /// The question.
        title: []const u8,
        /// What happens if they say yes.
        message: []const u8 = "",
        /// Say what it does, such as "Delete", not "OK".
        confirm_label: []const u8 = "OK",
        /// Empty leaves the button out, for plain messages.
        cancel_label: []const u8 = "Cancel",
        /// The confirming button destroys something.
        danger: bool = false,
        /// Sent by the confirming button.
        confirm: Action,
        /// Sent by the other one, and by Escape.
        cancel: Action,
        width: f32 = 380,
        /// Which button has focus when it opens. Null puts it on the first.
        initial_focus: ?enum { confirm, cancel } = null,
        /// Give focus back to what had it when the question goes away.
        restore_focus: bool = true,
    };
}

/// Options of `View.treeItem`.
pub fn TreeItemOptions(comptime Action: type) type {
    return struct {
        /// The words of the item.
        label: []const u8,
        /// A mark before them.
        glyph: ?widget.Glyph = null,
        /// Has, or may have, items under it.
        expandable: bool = false,
        /// Open the first time it is shown.
        initially_open: bool = false,
        /// Whether it is chosen.
        selected: bool = false,
        /// Off, it is greyed out and cannot be used.
        enabled: bool = true,
        /// Clicked, or Enter pressed. Without one a click opens and closes it.
        activate: ?Action = null,
        /// Its place among the items shown, which `select` sends.
        index: usize = 0,
        /// The item was chosen. Ctrl and Shift say how, see `Selection`.
        select: ?Handler(Action, SelectEvent) = null,
    };
}

/// A column of a table.
pub const Column = struct {
    /// The words at the top.
    title: []const u8,
    /// Logical pixels, or a share of what the fixed ones leave. A column the
    /// user resized keeps the width they gave it.
    width: union(enum) { px: f32, share: f32 } = .{ .share = 1 },
    /// Where cells and the title sit in the column.
    alignment: enum { start, center, end } = .start,
    /// The title can be pressed, which sends `sort_change`.
    sortable: bool = false,
    /// Its right edge can be dragged.
    resizable: bool = true,
    /// How narrow and how wide it can be made.
    min_width: f32 = 40,
    max_width: f32 = 2000,
};

/// The column a table is sorted by, for its arrow.
pub const Sort = struct { column: usize, descending: bool = false };

/// Options of `View.table`.
pub fn TableOptions(comptime Action: type) type {
    return struct {
        /// From left to right.
        columns: []const Column,
        /// How many rows there are.
        count: usize,
        /// The same for all of them.
        row_height: f32 = 34,
        /// The column with the arrow. The app does the sorting.
        sort: ?Sort = null,
        /// A sortable header was pressed. Sends the column.
        sort_change: ?Handler(Action, usize) = null,
        /// A column's edge was dragged. The table keeps the width itself;
        /// this is for apps that save it.
        column_resize: ?Handler(Action, ColumnWidth) = null,
        /// Rows are chosen with Ctrl and Shift too, and Ctrl+A chooses all.
        multi_select: bool = false,
        /// Headers can be dragged, or moved with Alt+Left and Alt+Right, to
        /// reorder the columns. The app reorders its columns and cells.
        column_move: ?Handler(Action, DropMove) = null,
        /// What screen readers call it.
        accessible_name: []const u8 = "",
        /// The box around it: size, spacing, colours.
        container: view.ContainerOptions = .{ .flex_grow = 1 },
    };
}

/// Options of `View.tableRow`.
pub fn TableRowOptions(comptime Action: type) type {
    return struct {
        /// The same ones the table has.
        columns: []const Column,
        /// Tint every other row.
        striped: bool = false,
        /// Its place in the table, which `select` sends.
        index: usize = 0,
        /// Whether it is chosen.
        selected: bool = false,
        height: f32 = 34,
        /// What screen readers call it.
        accessible_name: []const u8 = "",
        /// Sent by a click or Enter.
        activate: ?Action = null,
        /// Sent for a right click.
        secondary_activate: ?Action = null,
        /// The row was chosen. Ctrl and Shift say how, see `Selection`.
        select: ?Handler(Action, SelectEvent) = null,
    };
}

/// Options of `View.calendar`.
pub fn CalendarOptions(comptime Action: type) type {
    return struct {
        /// The chosen day.
        value: ?Date = null,
        /// Marked, and the month shown when there is no value.
        today: ?Date = null,
        /// Days before and after these cannot be chosen.
        min: ?Date = null,
        max: ?Date = null,
        /// 0 is Monday, 6 Sunday.
        first_weekday: u8 = 0,
        /// Sends the day that was chosen.
        change: ?Handler(Action, Date) = null,
    };
}

/// Options of `View.datePicker`.
pub fn DatePickerOptions(comptime Action: type) type {
    return struct {
        /// The calendar that opens, with the value in it.
        calendar: CalendarOptions(Action) = .{},
        /// Shown while no day is chosen.
        placeholder: []const u8 = "Pick a date",
        /// What screen readers call it.
        accessible_name: ?[]const u8 = null,
        width: ?props.Length = .{ .px = 180 },
        /// Off, it is greyed out and cannot be used.
        enabled: Input(bool) = .val(true),
    };
}

/// Options of `View.colorPicker`.
pub fn ColorPickerOptions(comptime Action: type) type {
    return struct {
        /// The colour it shows.
        value: Rgba,
        /// Offer a slider for how see-through it is.
        alpha: bool = false,
        /// Offered below the sliders.
        swatches: []const Rgba = &.{},
        /// Sends the colour, also while a slider moves.
        change: ?Handler(Action, Rgba) = null,
    };
}

/// What a slider of the colour picker changes.
pub const ColorChannel = enum(u32) { hue, saturation, value, alpha, hex };

/// `base` with one channel replaced.
pub fn withChannel(base: Rgba, channel: ColorChannel, v: f32) Rgba {
    var hsv = core.color.toHsv(base);
    switch (channel) {
        // A full turn is red again, and must not read back as zero.
        .hue => hsv.h = @min(v, 0.9999),
        .saturation => hsv.s = v,
        .value => hsv.v = v,
        .alpha => return .{ .r = base.r, .g = base.g, .b = base.b, .a = v },
        .hex => return base,
    }
    return core.color.fromHsv(hsv, base.a);
}

/// Options of `View.formField`.
pub const FormFieldOptions = struct {
    /// Shown above the control, and its name for screen readers.
    label: []const u8,
    /// Shown below the control.
    help: []const u8 = "",
    /// Replaces the help text and is announced. Empty when all is well.
    problem: []const u8 = "",
    /// Marks the label.
    required: bool = false,
    /// The box around it: size, spacing, colours.
    container: view.ContainerOptions = .{ .gap = 6 },
};

/// How a message reads: the colour of its mark and what screen readers make
/// of it.
pub const Tone = enum(u8) { info, success, warning, failure };

fn toneColor(t: Tone) view.ThemeColor {
    return switch (t) {
        .info => .accent,
        .success => .success,
        .warning => .warning,
        .failure => .danger,
    };
}

/// Options of `View.toggleButton`.
pub fn ToggleButtonOptions(comptime Action: type) type {
    return struct {
        /// The words on it.
        label: []const u8 = "",
        /// Shown before the label, or alone.
        glyph: ?widget.Glyph = null,
        /// Needed when there is no label.
        accessible_name: ?[]const u8 = null,
        /// Whether it is down.
        pressed: bool = false,
        /// Off, it is greyed out and cannot be used.
        enabled: Input(bool) = .val(true),
        height: f32 = 34,
        width: ?props.Length = null,
        margin: ?Insets = null,
        /// Pressed, whichever way it now is. The app flips its own state.
        activate: ?Action = null,
    };
}

/// Options of `View.radioGroup`.
pub fn RadioGroupOptions(comptime Action: type) type {
    return struct {
        /// The words beside each.
        options: []const []const u8,
        /// The position of the chosen one. Null when none is.
        selected: ?usize = null,
        /// How the options line up, and so which arrow keys move between them.
        axis: enum { vertical, horizontal } = .vertical,
        /// What screen readers call it.
        accessible_name: []const u8 = "",
        /// Off, it is greyed out and cannot be used.
        enabled: bool = true,
        /// Space between options.
        gap: f32 = 6,
        /// Sends the position of the option chosen, by a click or the arrow keys.
        change: ?Handler(Action, usize) = null,
    };
}

/// Options of `View.banner`.
pub fn BannerOptions(comptime Action: type) type {
    return struct {
        /// What kind of message it is, which sets the mark and how it is
        /// announced.
        tone: Tone = .info,
        /// The message.
        title: []const u8,
        /// More about it.
        body: []const u8 = "",
        /// A button on the banner. Empty leaves it out.
        action_label: []const u8 = "",
        /// Sent by that button.
        action: ?Action = null,
        /// With one, the banner has a close button that sends it. The app
        /// stops showing the banner.
        dismiss: ?Action = null,
        margin: ?Insets = null,
    };
}

/// Options of `View.avatar`.
pub const AvatarOptions = struct {
    /// The person or thing it stands for. Its initials are shown, and
    /// screen readers say it.
    name: []const u8,
    /// Width and height.
    size: f32 = 32,
    /// A picture to show instead of initials: a file, encoded bytes or a texture.
    picture: ?view.ImageSource = null,
    /// Picked from the name when null, so the same name keeps its colour.
    color: ?Input(Rgba) = null,
    margin: ?Insets = null,
};

/// Options of `View.card`.
pub fn CardOptions(comptime Action: type) type {
    return struct {
        /// At the top of the card. Empty leaves it out.
        title: []const u8 = "",
        /// Under the title, quieter.
        subtitle: []const u8 = "",
        /// Makes the whole card a control.
        activate: ?Action = null,
        /// Drawn as the chosen one.
        selected: bool = false,
        /// What screen readers call it.
        accessible_name: ?[]const u8 = null,
        /// The box around it: size, spacing, colours.
        container: view.ContainerOptions = .{ .padding = .all(16), .gap = 8 },
    };
}

/// Options of `View.emptyState`.
pub fn EmptyStateOptions(comptime Action: type) type {
    return struct {
        /// What is missing.
        title: []const u8,
        /// What to do about it.
        body: []const u8 = "",
        /// A mark above the words.
        glyph: ?widget.Glyph = .info,
        /// A button below them. Empty leaves it out.
        action_label: []const u8 = "",
        /// Sent by that button.
        action: ?Action = null,
        /// The box around it: size, spacing, colours.
        container: view.ContainerOptions = .{ .padding = .all(32), .gap = 8, .align_items = .center, .justify_content = .center, .flex_grow = 1 },
    };
}

/// Options of `View.breadcrumb`.
pub fn BreadcrumbOptions(comptime Action: type) type {
    return struct {
        /// From the top down. The last is where the user is.
        items: []const []const u8,
        /// What screen readers call it.
        accessible_name: []const u8 = "Breadcrumb",
        /// One above the last was chosen. Sends its position.
        navigate: ?Handler(Action, usize) = null,
    };
}

/// Options of `View.pagination`.
pub fn PaginationOptions(comptime Action: type) type {
    return struct {
        /// Counting from 0.
        page: usize,
        /// How many pages there are.
        count: usize,
        /// Pages shown on each side of the current one before a gap.
        around: usize = 1,
        /// What screen readers call it.
        accessible_name: []const u8 = "Pages",
        /// Sends the page to go to, counting from 0.
        change: ?Handler(Action, usize) = null,
    };
}

/// Options of `View.stepper`.
pub fn StepperOptions(comptime Action: type) type {
    return struct {
        /// The name of each step.
        steps: []const []const u8,
        /// The step being done. Those before it are complete.
        current: usize = 0,
        /// Which way they run.
        axis: enum { horizontal, vertical } = .horizontal,
        /// What screen readers call it.
        accessible_name: []const u8 = "Progress",
        /// A step was chosen. Only complete steps and the current one can be.
        change: ?Handler(Action, usize) = null,
    };
}

/// Two ends of a range, as a range slider sends them.
pub const Range = extern struct { low: f32, high: f32 };

/// How a click or key changes which rows are chosen.
pub const SelectMode = enum(u8) {
    /// Only this row: a plain click, or the arrow keys.
    replace,
    /// This row in or out, the others kept: Ctrl and a click, or Ctrl+Space.
    toggle,
    /// Every row from the last one chosen plainly to this one: Shift.
    extend,
    /// Every row: Ctrl+A.
    all,
};

/// A row of a list, tree or table was chosen, as `select` sends it.
pub const SelectEvent = extern struct {
    index: u32,
    mode: SelectMode,
};

/// A table column's new width, as `column_resize` sends it.
pub const ColumnWidth = extern struct { column: u32, width: f32 };

/// An item dragged to a new place, by the pointer or Alt and the arrow keys,
/// as a drop zone's `move` sends it. The app moves the item: it is taken out
/// of place `from` of list `from_list` and put at place `to` of `to_list`,
/// `to` counting after it was taken out. Lists are the zones' `id`s.
pub const DropMove = extern struct {
    from_list: u32,
    from: u32,
    to_list: u32,
    to: u32,

    /// Carry out the move on the app's lists, `lists[id]` being the zone
    /// with that `id`. Lists that hold their items in place need room for
    /// one more.
    pub fn apply(m: DropMove, comptime T: type, allocator: std.mem.Allocator, lists: []const *std.ArrayList(T)) !void {
        if (m.from_list >= lists.len or m.to_list >= lists.len) return error.NoSuchList;
        const src = lists[m.from_list];
        if (m.from >= src.items.len) return error.NoSuchItem;
        const dst = lists[m.to_list];
        // Make room first, so nothing is lost when that fails.
        if (src != dst) try dst.ensureUnusedCapacity(allocator, 1);
        const item = src.orderedRemove(m.from);
        dst.insertAssumeCapacity(@min(m.to, dst.items.len), item);
    }
};

/// The value structs widgets send inside actions. Hot reload carries them
/// across as bytes, so they hold no pointers.
pub const struct_payloads = .{ Range, SelectEvent, ColumnWidth, DropMove, @import("text_field.zig").TextCaret };

/// What `drop_zone` holds: a zone's id, group and axis, in one number.
pub const ZoneSpec = struct {
    id: u32,
    group: u16,
    axis: @import("drag_drop.zig").Axis,

    pub fn pack(z: ZoneSpec) i64 {
        return @bitCast(@as(u64, z.id) | @as(u64, z.group) << 32 | @as(u64, @backingInt(z.axis)) << 48);
    }

    pub fn unpack(v: i64) ZoneSpec {
        const u: u64 = @bitCast(v);
        return .{ .id = @truncate(u), .group = @truncate(u >> 32), .axis = @fromBackingInt(@as(u8, @truncate(u >> 48))) };
    }
};

/// Options of `View.dropZone`.
pub fn DropZoneOptions(comptime Action: type) type {
    return struct {
        /// Which list this is, in the `DropMove`s it sends.
        id: u32 = 0,
        /// Items move between zones of the same group, and stay out of others.
        group: u16 = 0,
        /// Which way the items run.
        axis: @import("drag_drop.zig").Axis = .vertical,
        /// What screen readers call it.
        accessible_name: []const u8 = "",
        /// Rows are chosen with Ctrl and Shift too, and Ctrl+A chooses all.
        multi_select: bool = false,
        /// The box around it: size, spacing, colours.
        container: view.ContainerOptions = .{ .gap = 2 },
        /// An item was dropped here, or moved with Alt and the arrow keys.
        move: ?Handler(Action, DropMove) = null,
    };
}

/// Which rows of a list, tree or table are chosen, kept by the app and fed
/// the `SelectEvent`s its rows send. Rows are counted from 0.
pub const Selection = struct {
    rows: std.DynamicBitSetUnmanaged = .{},
    /// Where Shift ranges start from: the row chosen last without Shift.
    anchor: ?usize = null,

    pub fn deinit(self: *Selection, allocator: std.mem.Allocator) void {
        self.rows.deinit(allocator);
        self.* = undefined;
    }

    pub fn contains(self: *const Selection, row: usize) bool {
        return row < self.rows.bit_length and self.rows.isSet(row);
    }

    pub fn count(self: *const Selection) usize {
        return self.rows.count();
    }

    /// The chosen rows in order.
    pub fn iterator(self: *const Selection) std.DynamicBitSetUnmanaged.Iterator(.{}) {
        return self.rows.iterator(.{});
    }

    pub fn clear(self: *Selection) void {
        self.rows.unsetAll();
        self.anchor = null;
    }

    /// Apply what a row sent. `total` is how many rows there are now.
    pub fn apply(self: *Selection, allocator: std.mem.Allocator, ev: SelectEvent, total: usize) !void {
        if (self.rows.bit_length != total) try self.rows.resize(allocator, total, false);
        if (total == 0) return self.clear();
        const at = @min(@as(usize, ev.index), total - 1);
        switch (ev.mode) {
            .replace => {
                self.rows.unsetAll();
                self.rows.set(at);
                self.anchor = at;
            },
            .toggle => {
                self.rows.toggle(at);
                self.anchor = at;
            },
            .extend => {
                const from = @min(self.anchor orelse at, total - 1);
                self.rows.unsetAll();
                self.rows.setRangeValue(.{ .start = @min(from, at), .end = @max(from, at) + 1 }, true);
            },
            .all => self.rows.setRangeValue(.{ .start = 0, .end = total }, true),
        }
    }
};

/// Options of `View.rangeSlider`.
pub fn RangeSliderOptions(comptime Action: type) type {
    return struct {
        /// Where the two thumbs are.
        low: f32,
        high: f32,
        /// The two ends.
        min: f32 = 0,
        max: f32 = 1,
        /// The values between that the thumbs can take.
        step: f32 = 0.01,
        /// Least distance the two thumbs keep.
        min_gap: f32 = 0,
        /// What screen readers call it.
        accessible_name: []const u8 = "Range",
        /// What screen readers call each thumb.
        low_name: []const u8 = "Minimum",
        high_name: []const u8 = "Maximum",
        /// Off, it is greyed out and cannot be used.
        enabled: bool = true,
        width: ?props.Length = .{ .px = 240 },
        flex_grow: f32 = 0,
        margin: ?Insets = null,
        /// Sends both ends whenever either thumb moves.
        change: ?Handler(Action, Range) = null,
    };
}

/// Size of a range slider's thumbs, which the runtime needs to turn a
/// pointer position into a value.
pub const thumb_size: f32 = 18;

/// Options of `View.tabBar`.
pub fn TabBarOptions(comptime Action: type) type {
    return struct {
        /// The words on each tab.
        tabs: []const []const u8,
        /// The position of the one shown.
        selected: usize = 0,
        /// What screen readers call it.
        accessible_name: []const u8 = "",
        /// Show a tab as soon as the arrow keys reach it. Off, Enter or Space
        /// shows it, for tabs that are slow to fill.
        follow_focus: bool = true,
        /// The box around it: size, spacing, colours.
        container: view.ContainerOptions = .{ .gap = 4 },
        /// Sends the position of the tab to show.
        change: ?Handler(Action, usize) = null,
    };
}

/// Options of `View.windowControls`.
pub const WindowControlsOptions = struct {
    /// Show restore instead of maximise.
    maximized: bool = false,
    minimize: bool = true,
    maximize: bool = true,
    /// Width of each button; the height is the bar's.
    width: f32 = 46,
    height: f32 = 32,
};

/// Options of `View.titleBar`.
pub const TitleBarOptions = struct {
    title: []const u8 = "",
    maximized: bool = false,
    height: f32 = 40,
    controls: bool = true,
    container: view.ContainerOptions = .{ .padding = .{ .left = 12 }, .gap = 8 },
};

/// Options of `View.progressRing`.
pub const ProgressRingOptions = struct {
    /// 0 to 1. Null for work whose length is not known: the ring turns.
    value: ?f32 = null,
    /// Width and height.
    size: f32 = 32,
    /// What screen readers call it.
    accessible_name: []const u8 = "Progress",
    /// The part that is done.
    color: ?Input(Rgba) = null,
    margin: ?Insets = null,
};

/// Options of `View.sheet`.
pub fn SheetOptions(comptime Action: type) type {
    return struct {
        /// The window edge it slides in from.
        side: @import("floating.zig").Side = .right,
        /// Width of a sheet at the left or right, height of one at the top or bottom.
        size: f32 = 360,
        /// Nothing behind it can be used, and a press there closes it.
        modal: bool = true,
        /// What screen readers call it.
        accessible_name: []const u8 = "",
        /// Escape, or a press beside a modal sheet. Without one only the app
        /// closes it, by no longer calling `sheet`.
        dismiss: ?Action = null,
        /// The control that gets focus when it opens, by the name of its key
        /// anywhere under the sheet: "done" for `.done`. The first one, else.
        initial_focus: ?[]const u8 = null,
        /// Give focus back to what had it when the sheet closes.
        restore_focus: bool = true,
        /// The box around it: size, spacing, colours.
        container: view.ContainerOptions = .{ .padding = .all(20), .gap = 12 },
    };
}

/// Initials of a name: the first letter of its first and last words.
pub fn initials(buf: *[8]u8, name: []const u8) []const u8 {
    var len: usize = 0;
    var words = std.mem.tokenizeAny(u8, name, " \t-_.");
    var first: ?[]const u8 = null;
    var last: ?[]const u8 = null;
    while (words.next()) |w| {
        if (first == null) first = w else last = w;
    }
    for ([_]?[]const u8{ first, last }) |maybe| {
        const w = maybe orelse continue;
        const n = std.unicode.utf8ByteSequenceLength(w[0]) catch 1;
        if (n > w.len or len + n > buf.len) continue;
        const cp = std.unicode.utf8Decode(w[0..n]) catch {
            buf[len] = w[0];
            len += 1;
            continue;
        };
        // ASCII letters are shown upper case; other scripts as written.
        if (cp < 0x80) {
            buf[len] = std.ascii.toUpper(@intCast(cp));
            len += 1;
        } else {
            @memcpy(buf[len..][0..n], w[0..n]);
            len += n;
        }
    }
    return buf[0..len];
}

/// A colour that stays with a name, light enough for white initials.
pub fn colorForName(name: []const u8) Rgba {
    const h = utils.hash.fnv1a64(name);
    const hue: f32 = @as(f32, @floatFromInt(h % 360)) / 360.0;
    return core.color.fromHsv(.{ .h = hue, .s = 0.5, .v = 0.62 }, 1);
}

/// Page numbers to show, with null for a gap: 1 … 4 5 6 … 20.
pub fn pageSlots(out: []?usize, page: usize, count: usize, around: usize) []const ?usize {
    var n: usize = 0;
    if (count == 0) return out[0..0];
    const lo = page -| around;
    const hi = @min(count - 1, page + around);
    var i: usize = 0;
    while (i < count and n < out.len) : (i += 1) {
        const near = i >= lo and i <= hi;
        // A gap of one page shows the page instead of the gap.
        const edge = i == 0 or i == count - 1 or (i == 1 and lo == 2) or (i == count - 2 and hi + 3 == count);
        if (near or edge) {
            out[n] = i;
            n += 1;
        } else if (n > 0 and out[n - 1] != null) {
            out[n] = null;
            n += 1;
        }
    }
    return out[0..n];
}

fn subKey(key: ids.Key, comptime part: []const u8) ids.Key {
    return ids.Key.item(utils.hash.combine(key.hashOf(), comptime utils.hash.fnv1a64(part)));
}

const no_pointer: view.LabelOptions = .{ .pointer_transparent = true };

pub fn Widgets(comptime Self: type, comptime Action: type) type {
    return struct {
        fn pathOf(self: *const Self, idx: u32) widget.PathId {
            return self.staged.nodes.items[idx].path;
        }

        fn stateOf(self: *const Self, path: widget.PathId) widget.State {
            return self.staged.widgetState(path);
        }

        /// State that starts out open.
        fn openState(self: *Self, path: widget.PathId, initially: bool) !bool {
            const store = self.staged.widgets orelse return initially;
            if (store.map.get(path)) |s| return s.open;
            if (initially) (try store.ptr(path)).open = true;
            return initially;
        }

        fn nodeOf(self: *Self, idx: u32) *descriptor.StagedNode {
            return &self.staged.nodes.items[idx];
        }

        /// A height or padding for the density of the theme in effect.
        fn dense(self: *const Self, base: f32) f32 {
            return self.metrics().dense(base);
        }

        fn flag(self: *Self, idx: u32, tag: props.PropTag, value: bool) !void {
            try self.addLateProp(idx, .{ .tag = tag, .value = .{ .bool_val = value } });
        }

        fn react(self: *Self, idx: u32, tag: props.PropTag, op: widget.Intent.Op, target: widget.PathId, arg: i32) !void {
            try self.addLateProp(idx, .{ .tag = tag, .value = .{ .intent = .{ .op = op, .target = target, .arg = arg } } });
        }

        fn filled(handler: anytype, value: anytype) ?Action {
            const h = handler orelse return null;
            return payload.withPayload(Action, h.action, value);
        }

        const surface: view.ContainerOptions = .{
            .background = .theme(.surface),
            .border_color = .theme(.border),
            .border_width = 1,
            .corner_radius = 8,
            .shadow_radius = 12,
            .enter = .{ .y = -4, .duration_ms = 110 },
            .exit = .{ .y = -4, .duration_ms = 90 },
        };

        /// `opts` on the look every popup shares.
        fn onSurface(opts: view.ContainerOptions) view.ContainerOptions {
            var o = opts;
            if (o.background == null) o.background = surface.background;
            if (o.border_color == null) o.border_color = surface.border_color;
            if (o.border_width == 0) o.border_width = surface.border_width;
            if (o.corner_radius == 0) o.corner_radius = surface.corner_radius;
            if (o.shadow_radius == 0) o.shadow_radius = surface.shadow_radius;
            if (o.enter == null) o.enter = surface.enter;
            if (o.exit == null) o.exit = surface.exit;
            return o;
        }

        /// A list hanging from `anchor` that scrolls when it does not fit.
        fn hangingList(self: *Self, key: ids.Key, target: widget.PathId, how: widget.Overlay, role: semantics.Role, min_width: f32) !Self {
            // A list that matches its anchor gets that width as its least width
            // from the runtime, which only applies while none is set here.
            const least: ?props.Length = if (how.flags.match_width) null else .{ .px = min_width };
            var outer = try self.floating(key, onSurface(.{ .min_width = least }), how, null);
            outer.setRole(.none);
            try react(self, outer.parent_index, .on_dismiss, .close, target, 0);
            var inner = try outer.scroll(.items, .{ .padding = .all(4), .gap = 1, .flex_shrink = 1, .min_height = .{ .px = 0 } });
            inner.setRole(role);
            try inner.arrowKeys(.vertical);
            return inner;
        }

        /// Content that opens when the widget added last is activated, or null
        /// while it is closed. The library keeps track of which it is.
        ///
        /// ```zig
        /// try v.button(.filters, .{ .label = "Filters" });
        /// if (try v.popover(.filter_panel, .{})) |panel| {
        ///     var p = panel;
        ///     try p.checkbox(.unread, .{ .label = "Unread only" });
        /// }
        /// ```
        pub fn popover(self: *Self, key: anytype, opts: PopoverOptions) !?Self {
            const idx = self.lastIndex() orelse return null;
            const target = pathOf(self, idx);
            const open = stateOf(self, target).open;
            try flag(self, idx, .expanded, open);
            try react(self, idx, .on_activate, .toggle, target, 0);
            if (!open) return null;
            var w = try self.floating(key, onSurface(opts.container), .{
                .anchor = .previous,
                .side = opts.side,
                .alignment = opts.alignment,
                .gap = opts.gap,
                .flags = .{ .modal = false, .scrim = false, .match_width = opts.match_width, .takes_focus = opts.takes_focus },
            }, null);
            try react(self, w.parent_index, .on_dismiss, .close, target, 0);
            if (opts.accessible_name.len > 0) try w.setName(opts.accessible_name);
            return w;
        }

        /// A button drawn as a row of label and glyph.
        fn faceButton(self: *Self, key: ids.Key, text: []const u8, name: []const u8, look: struct {
            glyph: ?widget.Glyph = null,
            chevron: bool = false,
            variant: props.ButtonVariant = .quiet,
            enabled: Input(bool) = .val(true),
            height: f32 = 34,
            width: ?props.Length = null,
            flex_grow: f32 = 0,
            margin: ?Insets = null,
            muted: bool = false,
        }) !u32 {
            const fill: struct { rest: ?view.ThemeColor, hover: view.ThemeColor, border: bool, text: view.ThemeColor } = switch (look.variant) {
                .primary => .{ .rest = .accent, .hover = .accent_hover, .border = false, .text = .background },
                .secondary => .{ .rest = .surface_raised, .hover = .border, .border = false, .text = .foreground },
                .quiet => .{ .rest = .surface, .hover = .surface_raised, .border = true, .text = .foreground },
                .destructive => .{ .rest = .danger, .hover = .danger, .border = false, .text = .background },
                .bare => .{ .rest = null, .hover = .surface_raised, .border = false, .text = .foreground },
            };
            const on = try look.enabled.current(self.graph);
            const ink: Input(Rgba) = .theme(if (!on) .disabled else if (look.muted) .muted else fill.text);
            var w = try self.interactive(key, .{
                .height = .{ .px = dense(self, look.height) },
                .width = look.width,
                .flex_grow = look.flex_grow,
                .margin = look.margin,
                .gap = 6,
                .padding = .{ .left = if (text.len > 0) 12 else 8, .right = if (look.chevron or text.len == 0) 8 else 12 },
                .corner_radius = 8,
                .background = if (fill.rest) |c| .theme(c) else null,
                .border_width = if (fill.border) 1 else 0,
                .border_color = if (fill.border) .theme(.border) else null,
                .states = .{ .hover = .{ .background = .theme(fill.hover) }, .pressed = .{ .background = .theme(fill.hover) } },
                .transition_ms = 90,
            }, .{ .accessible_name = name, .enabled = look.enabled });
            const idx = w.parent_index;
            var line = try w.row(.face, .{ .gap = 6, .align_items = .center, .height = .{ .percent = 1 }, .pointer_transparent = true });
            if (look.glyph) |g| try line.glyph(.glyph, g, .{ .color = ink });
            if (text.len > 0) try line.label(.text, text, .{ .color = ink, .font_size = 14, .weight = 500, .flex_grow = 1, .overflow = .ellipsis, .pointer_transparent = true });
            if (look.chevron) try line.glyph(.arrow, .chevron_down, .{ .size = 14, .color = ink });
            return idx;
        }

        /// A button that opens a menu. Returns the menu to fill while it is open.
        ///
        /// ```zig
        /// if (try v.menu(.file, .{ .label = "File" })) |menu| {
        ///     var m = menu;
        ///     try m.menuItem(.open, .{ .label = "Open…", .shortcut = "Ctrl+O", .activate = .open });
        ///     try m.menuDivider(.line);
        ///     try m.menuItem(.quit, .{ .label = "Quit", .activate = .quit });
        /// }
        /// ```
        pub fn menu(self: *Self, key: anytype, opts: MenuOptions) !?Self {
            const k = ids.normalizeKey(key);
            const idx = try faceButton(self, k, opts.label, opts.accessible_name orelse opts.label, .{
                .glyph = opts.glyph,
                .chevron = opts.chevron,
                .variant = opts.variant,
                .enabled = opts.enabled,
                .height = opts.height,
            });
            const target = pathOf(self, idx);
            const open = stateOf(self, target).open;
            try flag(self, idx, .expanded, open);
            try react(self, idx, .on_activate, .toggle, target, 0);
            try react(self, idx, .on_hover, .open, target, 0);
            if (!open) return null;
            return try hangingList(self, subKey(k, "menu"), target, .{
                .anchor = .previous,
                .alignment = opts.alignment,
                .flags = .{ .modal = false, .scrim = false, .menu = true },
            }, .menu, opts.min_width);
        }

        /// A menu that opens at the pointer after a right click anywhere in this
        /// container. Null while it is closed.
        pub fn contextMenu(self: *Self, key: anytype, opts: struct { min_width: f32 = 200 }) !?Self {
            try self.ensureEpoch();
            const k = ids.normalizeKey(key);
            const target = widget.childPath(pathOf(self, self.parent_index), k);
            try react(self, self.parent_index, .on_secondary, .open_here, target, 0);
            const s = stateOf(self, target);
            if (!s.open) return null;
            return try hangingList(self, k, target, .{
                .anchor = .point,
                .x = s.x,
                .y = s.y,
                .gap = 2,
                .flags = .{ .modal = false, .scrim = false, .menu = true },
            }, .menu, opts.min_width);
        }

        /// A row of `menu` buttons. Once one is open the pointer and the arrow
        /// keys move between them.
        pub fn menuBar(self: *Self, key: anytype, opts: ListOptions) !Self {
            var o = opts.container;
            if (o.align_items == null) o.align_items = .center;
            var w = try self.row(key, o);
            w.setRole(.menu_bar);
            if (opts.accessible_name.len > 0) try w.setName(opts.accessible_name);
            try w.arrowKeys(.horizontal);
            const one_stop: widget.Roving = .{};
            try self.staged.addProp(w.parent_index, .{
                .tag = .roving,
                .value = .{ .u32_val = one_stop.toInt() },
            });
            return w;
        }

        /// A row of buttons the arrow keys move between, one stop for Tab.
        pub fn toolbar(self: *Self, key: anytype, opts: ListOptions) !Self {
            const w = try menuBar(self, key, opts);
            self.staged.nodes.items[w.parent_index].role = .toolbar;
            return w;
        }

        /// A column of rows the arrow keys and typed letters move between.
        pub fn list(self: *Self, key: anytype, opts: ListOptions) !Self {
            var w = try self.column(key, opts.container);
            w.setRole(.list);
            if (opts.accessible_name.len > 0) try w.setName(opts.accessible_name);
            try w.arrowKeys(.vertical);
            if (opts.multi_select) try w.addLateProp(w.parent_index, .{ .tag = .multi_select, .value = .{ .bool_val = true } });
            return w;
        }

        /// One row of a `list`: a label, maybe a glyph and a detail.
        pub fn listItem(self: *Self, key: anytype, opts: ListItemOptions(Action)) !void {
            const idx = try line_item(self, key, .list_item, .{ .label = opts.label, .detail = opts.detail, .glyph = opts.glyph, .enabled = opts.enabled, .selected = opts.selected });
            nodeOf(self, idx).selected = opts.selected;
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
            if (opts.secondary_activate) |act| try self.recordAction(idx, .secondary_activate, act);
            try selectable(self, idx, opts.index, opts.select);
        }

        /// Make the widget added last a row of item `index` that sends
        /// `select` when clicked or reached with the arrow keys, Ctrl and
        /// Shift saying how, as list items do. For grids of cards and the like.
        pub fn selects(self: *Self, index: usize, handler: Handler(Action, SelectEvent)) !void {
            const idx = self.lastIndex() orelse return;
            try selectable(self, idx, index, handler);
        }

        /// A row that sends `select` when clicked or reached with the keys.
        fn selectable(self: *Self, idx: u32, index: usize, handler: ?Handler(Action, SelectEvent)) !void {
            const h = handler orelse return;
            try self.recordAction(idx, .value_change, h.action);
            try react(self, idx, .on_activate, .select, 0, @intCast(@min(index, std.math.maxInt(i32))));
        }

        const Face = struct {
            label: []const u8,
            detail: []const u8 = "",
            glyph: ?widget.Glyph = null,
            mark: ?widget.Glyph = null,
            /// Keep room for a mark even when there is none.
            marks: bool = false,
            arrow: bool = false,
            enabled: bool = true,
            danger: bool = false,
            selected: bool = false,
            /// Marked for Enter while focus stays in a field, which is not
            /// the same as chosen.
            highlighted: bool = false,
            focusable: bool = true,
        };

        /// One line of a menu or list.
        fn line_item(self: *Self, key: anytype, role: semantics.Role, f: Face) !u32 {
            var w = try self.interactive(key, .{
                .height = .{ .px = dense(self, 30) },
                .flex_shrink = 0,
                .corner_radius = 5,
                .padding = .symmetric(dense(self, 10), 0),
                .background = if (f.highlighted) .theme(.surface_raised) else null,
                .states = .{
                    .hover = .{ .background = .theme(.surface_raised) },
                    .focused = .{ .background = .theme(.surface_raised) },
                    .selected = .{ .background = .theme(.surface_raised) },
                },
            }, .{ .accessible_name = f.label, .enabled = .val(f.enabled), .selected = .val(f.selected), .focusable = f.focusable });
            w.setRole(role);
            if (f.highlighted) try w.addLateProp(w.parent_index, .{ .tag = .highlighted, .value = .{ .bool_val = true } });
            const ink: Input(Rgba) = .theme(if (!f.enabled) .disabled else if (f.danger) .danger else .foreground);
            var row = try w.row(.face, .{ .gap = 8, .align_items = .center, .height = .{ .percent = 1 }, .pointer_transparent = true });
            if (f.mark) |m| {
                try row.glyph(.mark, m, .{ .size = 14, .color = .theme(if (f.enabled) .accent else .disabled) });
            } else if (f.marks) _ = try row.panel(.mark, .{ .width = .{ .px = 14 }, .flex_shrink = 0 });
            if (f.glyph) |g| try row.glyph(.glyph, g, .{ .color = ink });
            try row.label(.text, f.label, .{ .color = ink, .flex_grow = 1, .overflow = .ellipsis, .pointer_transparent = true });
            if (f.detail.len > 0) try row.label(.detail, f.detail, .{ .color = .theme(.muted), .font_size = 13, .pointer_transparent = true, .margin = .{ .left = 16 } });
            if (f.arrow) try row.glyph(.arrow, .chevron_right, .{ .size = 14, .color = .theme(.muted) });
            return w.parent_index;
        }

        pub fn menuItem(self: *Self, key: anytype, opts: MenuItemOptions(Action)) !void {
            const idx = try line_item(self, key, if (opts.checked != null) .menu_item_check else .menu_item, .{
                .label = opts.label,
                .detail = opts.shortcut,
                .glyph = opts.glyph,
                .mark = if (opts.checked == true) .check else null,
                .marks = opts.checked != null,
                .enabled = opts.enabled,
                .danger = opts.danger,
            });
            if (opts.checked) |c| nodeOf(self, idx).checked = c;
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
            if (!opts.keep_open) try react(self, idx, .on_activate, .close_menus, 0, 0);
        }

        pub fn menuDivider(self: *Self, key: anytype) !void {
            try self.divider(key, .{ .margin = .symmetric(6, 4) });
        }

        /// A small title above a group of items.
        pub fn menuHeading(self: *Self, key: anytype, text: []const u8) !void {
            try self.label(key, text, .{ .font_size = 12, .weight = 600, .color = .theme(.muted), .margin = .{ .left = 10, .top = 6, .bottom = 4 } });
        }

        /// An item that opens another menu beside it.
        pub fn submenu(self: *Self, key: anytype, opts: struct { label: []const u8, glyph: ?widget.Glyph = null, enabled: bool = true, min_width: f32 = 180 }) !?Self {
            const k = ids.normalizeKey(key);
            const idx = try line_item(self, k, .menu_item, .{ .label = opts.label, .glyph = opts.glyph, .arrow = true, .enabled = opts.enabled });
            const target = pathOf(self, idx);
            const open = stateOf(self, target).open;
            try flag(self, idx, .expanded, open);
            try react(self, idx, .on_activate, .open, target, 0);
            try react(self, idx, .on_hover, .open, target, 0);
            if (!open) return null;
            return try hangingList(self, subKey(k, "menu"), target, .{
                .anchor = .previous,
                .side = .right,
                .gap = 2,
                .flags = .{ .modal = false, .scrim = false, .menu = true },
            }, .menu, opts.min_width);
        }

        /// A button showing the chosen option, which opens the list of them.
        ///
        /// ```zig
        /// try v.select(.size, .{ .options = &.{ "Small", "Large" }, .selected = app.size, .change = .to(.size_picked) });
        /// ```
        pub fn select(self: *Self, key: anytype, opts: SelectOptions(Action)) !void {
            const k = ids.normalizeKey(key);
            const chosen: ?usize = if (opts.selected) |i| if (i < opts.options.len) i else null else null;
            const text = if (chosen) |i| opts.options[i] else opts.placeholder;
            const idx = try faceButton(self, k, text, opts.accessible_name orelse opts.placeholder, .{
                .chevron = true,
                .enabled = opts.enabled,
                .height = opts.height,
                .width = opts.width,
                .flex_grow = opts.flex_grow,
                .margin = opts.margin,
                .muted = chosen == null,
            });
            const target = pathOf(self, idx);
            const open = stateOf(self, target).open;
            nodeOf(self, idx).role = .combobox;
            nodeOf(self, idx).label_slice = nodeOf(self, idx).label_slice orelse try self.staged.copyString(text);
            try flag(self, idx, .expanded, open);
            try react(self, idx, .on_activate, .toggle, target, 0);
            try react(self, idx, .on_hover, .open, target, 0);
            if (!open) return;
            var items = try hangingList(self, subKey(k, "list"), target, .{
                .anchor = .previous,
                .flags = .{ .modal = false, .scrim = false, .match_width = true, .menu = true },
            }, .listbox, 80);
            for (opts.options, 0..) |o, i| {
                const at = try line_item(&items, i, .option, .{ .label = o, .mark = if (chosen == i) .check else null, .marks = true, .selected = chosen == i });
                if (filled(opts.change, i)) |act| try items.recordAction(at, .activate, act);
                try react(&items, at, .on_activate, .close_menus, 0, 0);
            }
        }

        /// A text field that offers completions while typing. Up and Down mark
        /// one, Enter or a click puts it into the field.
        pub fn autocomplete(self: *Self, key: anytype, opts: AutocompleteOptions(Action)) !void {
            const k = ids.normalizeKey(key);
            const target = widget.childPath(pathOf(self, self.parent_index), k);
            const s = stateOf(self, target);
            const open = s.open and opts.options.len > 0;
            const marked: usize = if (open) @intCast(@mod(s.value, @as(i64, @intCast(opts.options.len)))) else 0;
            try self.textField(k, .{
                .placeholder = opts.placeholder,
                .accessible_name = opts.accessible_name,
                .value = opts.value,
                .enabled = opts.enabled,
                .width = opts.width,
                .height = opts.height,
                .change = opts.change,
                .submit = if (open) filled(opts.choose, marked) else opts.submit,
            });
            const idx = self.lastIndex().?;
            nodeOf(self, idx).role = .combobox;
            try flag(self, idx, .expanded, open);
            try react(self, idx, .on_text_change, .restart, target, 0);
            if (!open) {
                if (opts.options.len > 0) try react(self, idx, .on_nav_down, .restart, target, 0);
                return;
            }
            try react(self, idx, .on_nav_down, .add_value, target, 1);
            try react(self, idx, .on_nav_up, .add_value, target, -1);
            try react(self, idx, .on_submit, .choose, target, 0);
            var items = try hangingList(self, subKey(k, "list"), target, .{
                .anchor = .previous,
                .flags = .{ .modal = false, .scrim = false, .match_width = true, .takes_focus = false },
            }, .listbox, 80);
            for (opts.options, 0..) |o, i| {
                const at = try line_item(&items, i, .option, .{ .label = o, .highlighted = i == marked, .selected = opts.selected == i, .mark = if (opts.selected == i) .check else null, .marks = opts.selected != null, .focusable = false });
                if (filled(opts.choose, i)) |act| try items.recordAction(at, .activate, act);
                try react(&items, at, .on_activate, .choose, target, 0);
            }
        }

        /// A heading that opens and closes the content below it, or null while
        /// that is closed. Several under each other make an accordion.
        pub fn disclosure(self: *Self, key: anytype, opts: DisclosureOptions) !?Self {
            const k = ids.normalizeKey(key);
            var w = try self.interactive(k, .{
                .height = .{ .px = dense(self, 34) },
                .corner_radius = 6,
                .padding = .symmetric(4, 0),
                .states = .{ .hover = .{ .background = .theme(.surface_raised) } },
                .transition_ms = 90,
            }, .{ .accessible_name = opts.title, .enabled = .val(opts.enabled) });
            const idx = w.parent_index;
            const target = pathOf(self, idx);
            const open = try openState(self, target, opts.initially_open);
            var face = try w.row(.face, .{ .gap = 6, .align_items = .center, .height = .{ .percent = 1 }, .pointer_transparent = true });
            try face.glyph(.arrow, if (open) .chevron_down else .chevron_right, .{ .size = 14, .color = .theme(.muted) });
            try face.label(.title, opts.title, .{ .weight = 600, .flex_grow = 1, .overflow = .ellipsis, .color = .theme(if (opts.enabled) .foreground else .disabled), .pointer_transparent = true });
            try flag(self, idx, .expanded, open);
            try react(self, idx, .on_activate, .toggle, target, 0);
            if (!open) return null;
            return try self.column(subKey(k, "body"), opts.container);
        }

        pub const Split = struct { first: Self, second: Self };

        /// Two panes with a divider the user can drag, or move with the arrow
        /// keys. The library remembers where it was left.
        pub fn split(self: *Self, key: anytype, opts: SplitOptions) !Split {
            const across = opts.axis == .horizontal;
            // The panes cut off what does not fit, so what is in them does not
            // keep the split from shrinking.
            var container = opts.container;
            if (container.min_width == null) container.min_width = .{ .px = 0 };
            if (container.min_height == null) container.min_height = .{ .px = 0 };
            var box = if (across) try self.row(key, container) else try self.column(key, container);
            const target = pathOf(self, box.parent_index);
            const s = stateOf(self, target);
            const size: f32 = if (s.has_value) @floatFromInt(s.value) else opts.initial;
            const first = try box.column(.first, .{
                .width = if (across) .{ .px = size } else null,
                .height = if (across) null else .{ .px = size },
                .flex_shrink = 0,
                .clip = .bounds,
            });
            var bar = try box.interactive(.divider, .{
                .width = if (across) .{ .px = 7 } else null,
                .height = if (across) null else .{ .px = 7 },
                .flex_shrink = 0,
                .cursor = if (across) .ew_resize else .ns_resize,
                .states = .{ .hover = .{ .background = .theme(.surface_raised) }, .focused = .{ .background = .theme(.surface_raised) }, .pressed = .{ .background = .theme(.accent) } },
                .transition_ms = 90,
            }, .{ .accessible_name = opts.accessible_name });
            bar.setRole(.separator);
            _ = try bar.panel(.line, .{
                .width = if (across) .{ .px = 1 } else null,
                .height = if (across) .{ .percent = 1 } else .{ .px = 1 },
                .margin = if (across) .{ .left = 3 } else .{ .top = 3 },
                .background = .theme(.border),
                .pointer_transparent = true,
            });
            try react(&box, bar.parent_index, .on_drag, if (across) .resize_x else .resize_y, target, widget.packLimits(opts.min_first, opts.min_second));
            const second = try box.column(.second, .{ .flex_grow = 1, .flex_shrink = 1, .flex_basis = .{ .px = 0 }, .clip = .bounds });
            return .{ .first = first, .second = second };
        }

        /// A few options side by side, one of them chosen.
        pub fn segmented(self: *Self, key: anytype, opts: SegmentedOptions(Action)) !void {
            const height = dense(self, opts.height);
            var box = try self.row(key, .{
                .height = .{ .px = height },
                .align_self = .start,
                .padding = .all(3),
                .gap = 2,
                .corner_radius = 8,
                .background = .theme(.track),
            });
            if (opts.accessible_name.len > 0) try box.setName(opts.accessible_name);
            try box.arrowKeys(.horizontal);
            for (opts.options, 0..) |o, i| {
                const on = i == opts.selected;
                try box.button(i, .{
                    .label = o,
                    .variant = .bare,
                    .height = .{ .px = height - 6 },
                    .corner_radius = 6,
                    .font_size = 14,
                    .enabled = .val(opts.enabled),
                    .style = .{
                        .background = if (on) .theme(.surface) else null,
                        .foreground = .theme(if (on) .foreground else .muted),
                        .transition_ms = 110,
                    },
                    .activate = filled(opts.change, i),
                });
                const n = nodeOf(&box, box.lastIndex().?);
                n.role = .radio;
                n.checked = on;
            }
        }

        /// Turns for as long as it is shown. Put it beside what is loading.
        pub fn spinner(self: *Self, key: anytype, opts: struct { size: f32 = 20, accessible_name: []const u8 = "Loading", color: ?Input(Rgba) = null }) !void {
            try self.glyph(key, .spinner, .{ .size = opts.size, .accessible_name = opts.accessible_name, .color = opts.color });
            nodeOf(self, self.lastIndex().?).role = .progressbar;
        }

        const bare_field: view.ControlStyle = .{ .background = .val(.transparent), .border = .val(.transparent), .border_width = 0 };

        fn fieldBox(self: *Self, key: anytype, width: ?props.Length, grow: f32) !Self {
            return self.row(key, .{
                .width = width,
                .flex_grow = grow,
                .height = .{ .px = dense(self, 36) },
                .align_items = .center,
                .corner_radius = 8,
                .border_width = 1,
                .border_color = .theme(.border),
                .background = .theme(.input),
                .states = .{ .focused = .{ .border = .theme(.focus_ring) } },
            });
        }

        /// A text field with a magnifier and a button that empties it.
        pub fn searchField(self: *Self, key: anytype, opts: SearchOptions(Action)) !void {
            var box = try fieldBox(self, key, opts.width, opts.flex_grow);
            try box.glyph(.icon, .search, .{ .color = .theme(.muted), .margin = .{ .left = 10 } });
            try box.textField(.query, .{
                .placeholder = opts.placeholder,
                .accessible_name = opts.accessible_name,
                .value = opts.value,
                .flex_grow = 1,
                .height = .{ .px = dense(self, 36) - 2 },
                .style = bare_field,
                .change = opts.change,
                .submit = opts.submit,
                .cancel = opts.cancel,
            });
            const field = pathOf(&box, box.lastIndex().?);
            if (opts.value) |v| if (v.len > 0) {
                try box.iconButton(.clear, .{ .glyph = .close, .size = 26, .accessible_name = "Clear", .margin = .{ .right = 4 } });
                try react(&box, box.lastIndex().?, .on_activate, .clear_field, field, 0);
            };
        }

        /// A field for a number, with buttons and the Up and Down keys to step it.
        pub fn numberField(self: *Self, key: anytype, opts: NumberFieldOptions(Action)) !void {
            var box = try fieldBox(self, key, opts.width, 0);
            var buf: [64]u8 = undefined;
            const text = widget.formatNumber(&buf, opts.value, opts.step);
            const k: ids.Key = .name("value");
            const Field = view.TextFieldOptions(Action);
            var f: Field = .{
                .accessible_name = opts.accessible_name,
                .enabled = .val(opts.enabled),
                .value = text,
                .flex_grow = 1,
                .width = .{ .px = 0 },
                .height = .{ .px = dense(self, 36) - 2 },
                .style = bare_field,
                .submit = opts.submit,
            };
            if (opts.change) |c| f.change = .{ .action = c.action };
            try box.textField(k, f);
            const idx = box.lastIndex().?;
            const target = pathOf(&box, idx);
            nodeOf(&box, idx).role = .spin_button;
            inline for (.{ .slider_value, .slider_min, .slider_max, .slider_step }, .{ opts.value, opts.min, opts.max, opts.step }) |tag, v| {
                try box.addLateProp(idx, .{ .tag = tag, .value = .{ .f32_val = @floatCast(v) } });
            }
            try box.iconButton(.less, .{ .glyph = .minus, .size = 28, .accessible_name = "Decrease", .enabled = .val(opts.enabled and opts.value > opts.min) });
            try react(&box, box.lastIndex().?, .on_activate, .step_field, target, -1);
            try box.iconButton(.more, .{ .glyph = .plus, .size = 28, .accessible_name = "Increase", .enabled = .val(opts.enabled and opts.value < opts.max), .margin = .{ .right = 3 } });
            try react(&box, box.lastIndex().?, .on_activate, .step_field, target, 1);
        }

        /// Text that does something when clicked, such as opening a page.
        pub fn link(self: *Self, key: anytype, text: []const u8, opts: LinkOptions(Action)) !void {
            var w = try self.interactive(key, .{ .align_self = .start, .margin = opts.margin, .corner_radius = 3 }, .{ .accessible_name = text, .enabled = .val(opts.enabled), .activate = opts.activate });
            w.setRole(.link);
            try w.label(.text, text, .{ .color = .theme(if (opts.enabled) .accent else .disabled), .font_size = opts.font_size, .pointer_transparent = true });
            _ = try w.panel(.underline, .{ .height = .{ .px = 1 }, .background = .theme(if (opts.enabled) .accent else .disabled), .opacity = .val(0.5), .pointer_transparent = true });
            if (opts.url) |url| if (url.len > 0) {
                try self.tip(url);
                try self.reaction(.on_activate, .{ .op = .open_url });
            };
        }

        /// A question in the middle of the window that has to be answered first.
        /// Call it while the app has something to ask.
        pub fn confirm(self: *Self, key: anytype, opts: ConfirmOptions(Action)) !void {
            var o = onSurface(.{ .width = .{ .px = opts.width }, .padding = .all(20), .gap = 10, .corner_radius = 12, .shadow_radius = 24 });
            o.enter = .{ .scale = 0.97, .duration_ms = 130 };
            o.exit = .{ .scale = 0.97, .duration_ms = 100 };
            var w = try self.floating(key, o, .{ .flags = .{ .outside_click = false, .restore_focus = opts.restore_focus } }, opts.cancel);
            if (opts.initial_focus) |f| try focusFirst(&w, @as([]const u8, @tagName(f)));
            try w.setName(opts.title);
            try w.heading(.title, opts.title, .{ .font_size = 18, .weight = 600, .wrap = .word });
            if (opts.message.len > 0) try w.label(.message, opts.message, .{ .wrap = .word, .color = .theme(.muted) });
            var buttons = try w.row(.buttons, .{ .gap = 8, .justify_content = .end, .margin = .{ .top = 8 } });
            if (opts.cancel_label.len > 0) try buttons.button(.cancel, .{ .label = opts.cancel_label, .variant = .quiet, .activate = opts.cancel });
            try buttons.button(.confirm, .{ .label = opts.confirm_label, .variant = if (opts.danger) .destructive else .primary, .activate = opts.confirm });
        }

        /// Holds `treeItem`s. Up and Down move between them, Right opens one and
        /// Left closes it or goes to the item it is in.
        pub fn tree(self: *Self, key: anytype, opts: ListOptions) !Self {
            var w = try list(self, key, opts);
            w.setRole(.tree);
            return w;
        }

        /// One item of a tree. Returns where to put the items under it while it
        /// is open.
        pub fn treeItem(self: *Self, key: anytype, opts: TreeItemOptions(Action)) !?Self {
            const k = ids.normalizeKey(key);
            var w = try self.interactive(k, .{
                .height = .{ .px = dense(self, 28) },
                .flex_shrink = 0,
                .corner_radius = 5,
                .padding = .symmetric(6, 0),
                .states = .{ .hover = .{ .background = .theme(.surface_raised) }, .selected = .{ .background = .theme(.surface_raised) } },
            }, .{ .accessible_name = opts.label, .enabled = .val(opts.enabled), .selected = .val(opts.selected), .activate = opts.activate });
            w.setRole(.tree_item);
            const idx = w.parent_index;
            try selectable(self, idx, opts.index, opts.select);
            const target = pathOf(self, idx);
            const open = opts.expandable and try openState(self, target, opts.initially_open);
            const ink: Input(Rgba) = .theme(if (opts.enabled) .foreground else .disabled);
            var face = try w.row(.face, .{ .gap = 6, .align_items = .center, .height = .{ .percent = 1 } });
            if (opts.expandable) {
                // The arrow opens the item without choosing it.
                var arrow = try face.interactive(.arrow, .{ .width = .{ .px = 16 }, .height = .{ .px = 20 }, .flex_shrink = 0, .justify_content = .center }, .{ .focusable = false, .accessible_name = if (open) "Close" else "Open" });
                arrow.setRole(.none);
                try arrow.glyph(.glyph, if (open) .chevron_down else .chevron_right, .{ .size = 14, .color = .theme(.muted) });
                try react(&face, arrow.parent_index, .on_activate, .toggle, target, 0);
                try flag(self, idx, .expanded, open);
                // Also what the arrow keys use, see `navKey`.
                if (opts.activate == null) {
                    try react(self, idx, .on_activate, .toggle, target, 0);
                } else try react(self, idx, .on_expand, .toggle, target, 0);
            } else _ = try face.panel(.arrow, .{ .width = .{ .px = 16 }, .flex_shrink = 0, .pointer_transparent = true });
            if (opts.glyph) |g| try face.glyph(.glyph, g, .{ .color = ink });
            try face.label(.text, opts.label, .{ .color = ink, .flex_grow = 1, .overflow = .ellipsis, .pointer_transparent = true });
            if (!open) return null;
            var under = try self.column(subKey(k, "items"), .{ .gap = 2, .padding = .{ .left = 16 }, .flex_shrink = 0 });
            under.setRole(.group);
            return under;
        }

        fn cellOptions(column: Column, resized: ?f32) view.ContainerOptions {
            var c = column;
            if (resized) |w| c.width = .{ .px = w };
            return .{
                .width = switch (c.width) {
                    .px => |w| .{ .px = w },
                    .share => null,
                },
                .flex_grow = switch (c.width) {
                    .px => 0,
                    .share => |s| s,
                },
                .flex_shrink = switch (c.width) {
                    .px => 0,
                    .share => 1,
                },
                .flex_basis = switch (c.width) {
                    .px => null,
                    .share => .{ .px = 0 },
                },
                .padding = .symmetric(10, 0),
                .height = .{ .percent = 1 },
                .align_items = .center,
                .justify_content = switch (c.alignment) {
                    .start => .start,
                    .center => .center,
                    .end => .end,
                },
                .clip = .bounds,
            };
        }

        /// The titles above a table's rows. `table` adds it by itself.
        pub fn tableHeader(self: *Self, key: anytype, columns: []const Column, sort: ?Sort, change: ?Handler(Action, usize)) !void {
            return tableHeaderWith(self, key, columns, sort, change, null, null);
        }

        fn tableHeaderWith(self: *Self, key: anytype, columns: []const Column, sort: ?Sort, change: ?Handler(Action, usize), resized: ?Handler(Action, ColumnWidth), moved: ?Handler(Action, DropMove)) !void {
            var row = try self.row(key, .{ .height = .{ .px = dense(self, 34) }, .flex_shrink = 0, .background = .theme(.surface) });
            row.setRole(.table_row);
            if (moved) |h| {
                // The header is a zone of its own: its cells reorder among themselves.
                try row.addLateProp(row.parent_index, .{ .tag = .drop_zone, .value = .{ .int_val = (ZoneSpec{ .id = 0, .group = column_group, .axis = .horizontal }).pack() } });
                try row.recordAction(row.parent_index, .value_change, h.action);
            }
            const in_table = tableOf(self, self.parent_index);
            for (columns, 0..) |c, i| {
                const sorted = if (sort) |s| s.column == i else false;
                const act = if (c.sortable) filled(change, i) else null;
                var o = cellOptions(c, columnWidth(self, in_table, i));
                o.position = .relative;
                if (act != null) o.states = .{ .hover = .{ .background = .theme(.surface_raised) } };
                var head = if (act != null or moved != null) try row.interactive(i, o, .{ .accessible_name = c.title, .activate = act }) else try row.row(i, o);
                // The cell is a column, so the line must span it to honour the alignment.
                var cell = if (act != null or moved != null) try head.row(.face, .{ .gap = 4, .align_items = .center, .height = .{ .percent = 1 }, .width = .{ .percent = 1 }, .justify_content = o.justify_content, .pointer_transparent = true }) else head;
                const at = row.lastIndex().?;
                nodeOf(&row, at).role = .column_header;
                // Screen readers say which way a sorted column runs.
                if (sorted) nodeOf(&row, at).tip_slice = if (sort.?.descending) "Sorted descending" else "Sorted ascending";
                try cell.label(.title, c.title, .{ .font_size = 13, .weight = 600, .color = .theme(if (sorted) .foreground else .muted), .overflow = .ellipsis, .pointer_transparent = act != null or moved != null });
                if (sorted) try cell.glyph(.order, if (sort.?.descending) .arrow_down else .arrow_up, .{ .size = 12, .color = .theme(.muted) });
                if (c.resizable and in_table != null) {
                    // A thin grip over the column's right edge.
                    var title_buf: [96]u8 = undefined;
                    var grip = try head.interactive(.edge, .{
                        .position = .absolute,
                        .inset = .{ .right = 0, .top = 0, .bottom = 0 },
                        .width = .{ .px = 7 },
                        .cursor = .ew_resize,
                        .background = .val(.transparent),
                        .states = .{ .hover = .{ .background = .theme(.border) }, .focused = .{ .background = .theme(.accent) }, .pressed = .{ .background = .theme(.accent) } },
                    }, .{ .accessible_name = std.fmt.bufPrint(&title_buf, "Resize {s}", .{c.title}) catch "Resize" });
                    grip.setRole(.separator);
                    try react(&head, grip.parent_index, .on_drag, .resize_column, columnPath(in_table.?, i), widget.packLimits(c.min_width, c.max_width));
                    if (resized) |h| try head.recordAction(grip.parent_index, .value_change, h.action);
                }
            }
        }

        /// One row of a table. Fill it with `cell`, once per column in order.
        pub const TableRow = struct {
            view: Self,
            columns: []const Column,
            next: usize = 0,
            /// The table it is in, for column widths.
            table: ?widget.PathId = null,

            pub fn cell(r: *TableRow) !Self {
                const i = r.next;
                r.next += 1;
                const c: Column = if (i < r.columns.len) r.columns[i] else .{ .title = "" };
                var w = try r.view.row(i, cellOptions(c, columnWidth(&r.view, r.table, i)));
                w.setRole(.table_cell);
                return w;
            }

            /// A cell with one line of text.
            pub fn text(r: *TableRow, value: []const u8) !void {
                var c = try r.cell();
                try c.label(.text, value, .{ .overflow = .ellipsis, .pointer_transparent = true });
            }
        };

        pub fn tableRow(self: *Self, key: anytype, opts: TableRowOptions(Action)) !TableRow {
            const o: view.ContainerOptions = .{
                .height = .{ .px = dense(self, opts.height) },
                .width = .{ .percent = 1 },
                .flex_shrink = 0,
                .background = if (opts.striped and opts.index % 2 == 1) .theme(.stripe) else null,
                .states = .{ .hover = .{ .background = .theme(.surface_raised) }, .selected = .{ .background = .theme(.surface_raised) } },
            };
            var w = if (opts.activate != null or opts.secondary_activate != null or opts.select != null) try self.interactive(key, o, .{
                .accessible_name = if (opts.accessible_name.len > 0) opts.accessible_name else null,
                .selected = .val(opts.selected),
                .activate = opts.activate,
                .secondary_activate = opts.secondary_activate,
            }) else try self.row(key, o);
            nodeOf(self, w.parent_index).selected = opts.selected;
            w.setRole(.table_row);
            try selectable(self, w.parent_index, opts.index, opts.select);
            const actionable = opts.activate != null or opts.secondary_activate != null or opts.select != null;
            try self.addLateProp(w.parent_index, .{ .tag = .a11y_pos, .value = .{ .u32_val = @intCast(opts.index + 1) } });
            // The row lays its cells out side by side, whichever kind it is.
            const inner = try w.row(.cells, .{ .height = .{ .percent = 1 }, .width = .{ .percent = 1 }, .pointer_transparent = actionable });
            self.staged.nodes.items[inner.parent_index].role = .none;
            return .{ .view = inner, .columns = opts.columns, .table = tableOf(self, self.parent_index) };
        }

        /// The path of the table a row is in, to find the widths the user
        /// gave its columns.
        fn tableOf(self: *const Self, from: u32) ?widget.PathId {
            var i = from;
            var guard: usize = 0;
            while (i != descriptor.none_index and guard < 64) : (guard += 1) {
                const n = self.staged.nodes.items[i];
                if (n.role == .table) return n.path;
                i = n.parent_index;
            }
            // Rows the runtime builds on their own start at the list, which
            // `table` left a note on.
            const store = self.staged.widgets orelse return null;
            const note = store.map.get(widget.childPath(self.staged.base_path, table_note)) orelse return null;
            return if (note.has_value) @bitCast(note.value) else null;
        }

        const table_note: ids.Key = .name("zer0:table");

        /// The drop group of table headers, apart from any an app would pick.
        const column_group: u16 = 0xc01;

        fn columnPath(table_path: widget.PathId, column: usize) widget.PathId {
            return widget.childPath(table_path, ids.Key.item(@as(u64, 0xc0_1000_0000) + column));
        }

        /// A column's width as the user left it, if they resized it.
        fn columnWidth(self: *const Self, table_path: ?widget.PathId, column: usize) ?f32 {
            const t = table_path orelse return null;
            const s = stateOf(self, columnPath(t, column));
            return if (s.has_value) @floatFromInt(s.value) else null;
        }

        /// A header and as many rows as there are, of which only those in sight
        /// are built. `build` adds row `i` with `tableRow`. `ctx` must outlive
        /// the view, as for `virtualList`.
        pub fn table(
            self: *Self,
            key: anytype,
            opts: TableOptions(Action),
            ctx: anytype,
            comptime build: fn (@TypeOf(ctx), *Self, usize) anyerror!void,
        ) !void {
            var box = try self.column(key, opts.container);
            box.setRole(.table);
            if (opts.accessible_name.len > 0) try box.setName(opts.accessible_name);
            if (opts.multi_select) try box.addLateProp(box.parent_index, .{ .tag = .multi_select, .value = .{ .bool_val = true } });
            // Rows are built only in sight; the table tells readers how many there are.
            try box.addLateProp(box.parent_index, .{ .tag = .a11y_set_size, .value = .{ .u32_val = @intCast(opts.count) } });
            try tableHeaderWith(&box, .header, opts.columns, opts.sort, opts.sort_change, opts.column_resize, opts.column_move);
            try box.divider(.line, .{});
            if (box.staged.widgets) |store| {
                // Tell the rows, built later on their own, which table they are in.
                const list_path = widget.childPath(pathOf(&box, box.parent_index), ids.Key.name("rows"));
                const note = try store.ptr(widget.childPath(list_path, table_note));
                note.value = @bitCast(pathOf(&box, box.parent_index));
                note.has_value = true;
            }
            try box.virtualList(.rows, .{
                .container = .{ .flex_grow = 1, .flex_shrink = 1, .flex_basis = .{ .px = 0 }, .min_height = .{ .px = 0 } },
                .rows = .{ .uniform = .{ .count = opts.count, .height = dense(&box, opts.row_height) } },
            }, ctx, build);
            const at = box.lastIndex().?;
            nodeOf(&box, at).role = .none;
            try box.addLateProp(at, .{ .tag = .nav, .value = .{ .nav_val = .vertical } });
        }

        /// A month of days to choose from.
        pub fn calendar(self: *Self, key: anytype, opts: CalendarOptions(Action)) !void {
            var box = try self.column(key, .{ .gap = 6, .width = .{ .px = 252 } });
            try calendarBody(&box, opts, null);
        }

        fn calendarBody(box: *Self, opts: CalendarOptions(Action), close: ?widget.PathId) !void {
            const target = pathOf(box, box.parent_index);
            const s = stateOf(box, target);
            const start = opts.value orelse opts.today orelse Date{ .year = 2000, .month = 1, .day = 1 };
            // The state counts months away from the one that would be shown.
            const month_index = @as(i64, start.year) * 12 + start.month - 1 + s.value;
            const year: i32 = @intCast(@divFloor(month_index, 12));
            const month: u8 = @intCast(@mod(month_index, 12) + 1);

            var head = try box.row(.head, .{ .align_items = .center, .gap = 4 });
            var buf: [32]u8 = undefined;
            const title = std.fmt.bufPrint(&buf, "{s} {d}", .{ month_names[month - 1], year }) catch "";
            try head.label(.title, title, .{ .weight = 600, .flex_grow = 1, .margin = .{ .left = 8 } });
            try head.iconButton(.before, .{ .glyph = .chevron_left, .accessible_name = "Previous month", .size = 30 });
            try react(&head, head.lastIndex().?, .on_activate, .add_value, target, -1);
            try head.iconButton(.after, .{ .glyph = .chevron_right, .accessible_name = "Next month", .size = 30 });
            try react(&head, head.lastIndex().?, .on_activate, .add_value, target, 1);

            var names = try box.row(.names, .{});
            for (0..7) |i| try names.label(i, weekday_names[(i + opts.first_weekday) % 7], .{ .width = .{ .px = 36 }, .text_align = .center, .font_size = 12, .color = .theme(.muted) });

            var days = try box.column(.days, .{});
            try days.arrowKeys(.both);
            const first: Date = .{ .year = year, .month = month, .day = 1 };
            const lead = (first.weekday() + 7 - opts.first_weekday % 7) % 7;
            for (0..6) |w| {
                var week = try days.row(w, .{});
                for (0..7) |i| {
                    const d = first.addDays(@as(i64, @intCast(w * 7 + i)) - lead);
                    const chosen = if (opts.value) |v| v.eql(d) else false;
                    const is_today = if (opts.today) |t| t.eql(d) else false;
                    const allowed = (opts.min == null or d.order(opts.min.?) != .lt) and (opts.max == null or d.order(opts.max.?) != .gt);
                    var num: [4]u8 = undefined;
                    var name: [40]u8 = undefined;
                    try week.button(i, .{
                        .label = std.fmt.bufPrint(&num, "{d}", .{d.day}) catch "",
                        .accessible_name = std.fmt.bufPrint(&name, "{d} {s} {d}", .{ d.day, month_names[d.month - 1], d.year }) catch "",
                        .variant = .bare,
                        .width = .{ .px = 36 },
                        .height = .{ .px = 32 },
                        .corner_radius = 6,
                        .font_size = 14,
                        .enabled = .val(allowed),
                        // Focus lands on the chosen day when the calendar opens.
                        .selected = .val(chosen),
                        .style = .{
                            // The chosen day has the fill of anything selected.
                            .foreground = .theme(if (chosen) .foreground else if (d.month != month) .disabled else if (is_today) .accent else .foreground),
                            .border = if (is_today) .theme(.accent) else null,
                            .border_width = if (is_today) 1 else null,
                        },
                        .activate = filled(opts.change, d),
                    });
                    const at = week.lastIndex().?;
                    if (close) |c| {
                        try react(&week, at, .on_activate, .close, c, 0);
                    } else if (d.month != month) try react(&week, at, .on_activate, .set_value, target, 0);
                }
            }
        }

        /// A button showing the chosen day, which opens a calendar.
        pub fn datePicker(self: *Self, key: anytype, opts: DatePickerOptions(Action)) !void {
            const k = ids.normalizeKey(key);
            var buf: [16]u8 = undefined;
            const text = if (opts.calendar.value) |v| std.fmt.bufPrint(&buf, "{f}", .{v}) catch "" else opts.placeholder;
            _ = try faceButton(self, k, text, opts.accessible_name orelse opts.placeholder, .{
                .glyph = .calendar,
                .width = opts.width,
                .enabled = opts.enabled,
                .height = 36,
                .muted = opts.calendar.value == null,
            });
            const target = pathOf(self, self.lastIndex().?);
            if (try popover(self, subKey(k, "calendar"), .{ .accessible_name = opts.placeholder, .container = .{ .padding = .all(10) } })) |panel| {
                var p = panel;
                var box = try p.column(.month, .{ .gap = 6, .width = .{ .px = 252 } });
                try calendarBody(&box, opts.calendar, target);
            }
        }

        /// Sliders for hue, saturation and brightness, and a field for the code.
        pub fn colorPicker(self: *Self, key: anytype, opts: ColorPickerOptions(Action)) !void {
            var box = try self.column(key, .{ .gap = 8, .width = .{ .px = 240 } });
            const c = opts.value.clamp();
            var hsv = core.color.toHsv(c);
            // Greys have no hue of their own, so remember the last one.
            if (box.staged.widgets) |store| {
                const s = try store.ptr(pathOf(&box, box.parent_index));
                if (hsv.s > 0.001 and hsv.v > 0.001) s.x = hsv.h else hsv.h = s.x;
            }
            // Zero saturation would lose the hue on the way back to the app.
            const base = core.color.fromHsv(.{ .h = hsv.h, .s = @max(hsv.s, 0.002), .v = @max(hsv.v, 0.002) }, c.a);
            const Row = struct { name: []const u8, channel: ColorChannel, value: f32 };
            const rows = [_]Row{
                .{ .name = "Hue", .channel = .hue, .value = hsv.h },
                .{ .name = "Saturation", .channel = .saturation, .value = hsv.s },
                .{ .name = "Brightness", .channel = .value, .value = hsv.v },
                .{ .name = "Opacity", .channel = .alpha, .value = c.a },
            };
            for (rows) |r| {
                if (r.channel == .alpha and !opts.alpha) continue;
                var line = try box.row(@backingInt(r.channel), .{ .align_items = .center, .gap = 8 });
                try line.label(.name, r.name, .{ .font_size = 13, .width = .{ .px = 76 }, .color = .theme(.muted) });
                const Slider = view.SliderOptions(Action);
                var s: Slider = .{ .accessible_name = r.name, .value = .val(r.value), .step = 0.005, .width = null, .flex_grow = 1 };
                if (opts.change) |h| s.change = .{ .action = h.action };
                try line.slider(.slider, s);
                try channel(&line, r.channel, base);
            }
            var last = try box.row(.code, .{ .align_items = .center, .gap = 8 });
            _ = try last.panel(.sample, .{ .width = .{ .px = 32 }, .height = .{ .px = 32 }, .corner_radius = 6, .border_width = 1, .border_color = .theme(.border), .background = .val(c) });
            const b = c.toBytes();
            var buf: [12]u8 = undefined;
            const code = if (opts.alpha)
                std.fmt.bufPrint(&buf, "#{x:0>2}{x:0>2}{x:0>2}{x:0>2}", .{ b[0], b[1], b[2], b[3] }) catch ""
            else
                std.fmt.bufPrint(&buf, "#{x:0>2}{x:0>2}{x:0>2}", .{ b[0], b[1], b[2] }) catch "";
            const Field = view.TextFieldOptions(Action);
            var f: Field = .{ .accessible_name = "Colour code", .value = code, .max_bytes = 9, .flex_grow = 1, .height = .{ .px = 32 } };
            if (opts.change) |h| f.change = .{ .action = h.action };
            try last.textField(.hex, f);
            try channel(&last, .hex, base);
            if (opts.swatches.len > 0) {
                var sw = try box.row(.swatches, .{ .gap = 6, .flex_wrap = .wrap });
                try sw.arrowKeys(.horizontal);
                for (opts.swatches, 0..) |colour, i| {
                    const cb = colour.toBytes();
                    var name: [8]u8 = undefined;
                    try sw.button(i, .{
                        .label = "",
                        .accessible_name = std.fmt.bufPrint(&name, "#{x:0>2}{x:0>2}{x:0>2}", .{ cb[0], cb[1], cb[2] }) catch "",
                        .variant = .bare,
                        .width = .{ .px = 22 },
                        .height = .{ .px = 22 },
                        .corner_radius = 5,
                        .style = .{ .background = .val(colour), .border = .theme(.border), .border_width = 1 },
                        .activate = filled(opts.change, colour),
                    });
                }
            }
        }

        fn channel(self: *Self, which: ColorChannel, base: Rgba) !void {
            const idx = self.lastIndex().?;
            try self.addLateProp(idx, .{ .tag = .color_channel, .value = .{ .u32_val = @backingInt(which) } });
            try self.addLateProp(idx, .{ .tag = .channel_base, .value = .{ .color = base } });
        }

        /// A caption above a control, with help or what is wrong with it below.
        /// Add the control to the writer it returns, then nothing else.
        pub fn formField(self: *Self, key: anytype, opts: FormFieldOptions) !Self {
            var box = try self.column(key, opts.container);
            // Screen readers name the control by the caption and describe it by the help or problem.
            try box.relatesParts();
            var head = try box.row(.caption, .{ .gap = 4 });
            try head.label(.text, opts.label, .{ .font_size = 14, .weight = 600 });
            try head.accessiblePart(.label);
            if (opts.required) try head.label(.required, "*", .{ .font_size = 14, .color = .theme(.danger), .accessible_name = "required" });
            const slot = try box.column(.control, .{});
            try box.accessiblePart(.control);
            if (opts.problem.len > 0) {
                try box.label(.problem, opts.problem, .{ .font_size = 13, .wrap = .word, .color = .theme(.danger) });
                nodeOf(&box, box.lastIndex().?).role = .alert;
                try box.accessiblePart(.description);
            } else if (opts.help.len > 0) {
                try box.label(.help, opts.help, .{ .font_size = 13, .wrap = .word, .color = .theme(.muted) });
                try box.accessiblePart(.description);
            }
            return slot;
        }

        /// A button that stays pressed until it is pressed again, such as Bold.
        pub fn toggleButton(self: *Self, key: anytype, opts: ToggleButtonOptions(Action)) !void {
            const k = ids.normalizeKey(key);
            const name = opts.accessible_name orelse opts.label;
            const on = try opts.enabled.current(self.graph);
            var w = try self.interactive(k, .{
                .height = .{ .px = dense(self, opts.height) },
                .width = opts.width,
                .margin = opts.margin,
                .gap = 6,
                .padding = .{ .left = if (opts.label.len > 0) 12 else 8, .right = if (opts.label.len > 0) 12 else 8 },
                .align_items = .center,
                .corner_radius = 8,
                .border_width = 1,
                .border_color = .theme(if (opts.pressed) .accent else .border),
                .background = .theme(if (opts.pressed) .surface_raised else .surface),
                .states = .{ .hover = .{ .background = .theme(.surface_raised) }, .pressed = .{ .background = .theme(.border) } },
                .transition_ms = 90,
            }, .{ .accessible_name = name, .enabled = opts.enabled, .activate = opts.activate });
            w.setRole(.toggle_button);
            nodeOf(self, w.parent_index).checked = opts.pressed;
            const ink: Input(Rgba) = .theme(if (!on) .disabled else if (opts.pressed) .accent else .foreground);
            var face = try w.row(.face, .{ .gap = 6, .align_items = .center, .height = .{ .percent = 1 }, .pointer_transparent = true });
            if (opts.glyph) |g| try face.glyph(.glyph, g, .{ .color = ink });
            if (opts.label.len > 0) try face.label(.text, opts.label, .{ .color = ink, .font_size = 14, .weight = 500, .pointer_transparent = true, .overflow = .ellipsis });
        }

        /// Options of which one is chosen. Tab reaches the group once; the arrow
        /// keys move through it and choose as they go.
        pub fn radioGroup(self: *Self, key: anytype, opts: RadioGroupOptions(Action)) !void {
            const across = opts.axis == .horizontal;
            var box = if (across) try self.row(key, .{ .gap = opts.gap * 2, .align_items = .center }) else try self.column(key, .{ .gap = opts.gap });
            if (opts.accessible_name.len > 0) try box.setName(opts.accessible_name);
            try box.arrowKeys(if (across) .horizontal else .vertical);
            try box.addLateProp(box.parent_index, .{ .tag = .roving, .value = .{ .u32_val = (widget.Roving{ .choose = true }).toInt() } });
            for (opts.options, 0..) |o, i| {
                try box.radio(i, .{ .label = o, .selected = .val(opts.selected == i), .enabled = .val(opts.enabled), .activate = filled(opts.change, i) });
            }
        }

        /// A message across the top of a page or panel, such as "You are offline".
        pub fn banner(self: *Self, key: anytype, opts: BannerOptions(Action)) !void {
            var box = try self.row(key, .{
                .gap = 12,
                .padding = .{ .top = 10, .bottom = 10, .left = 12, .right = 8 },
                .align_items = .center,
                .margin = opts.margin,
                .corner_radius = 8,
                .border_width = 1,
                .border_color = .theme(toneColor(opts.tone)),
                .background = .theme(.surface),
                .flex_shrink = 0,
            });
            box.setRole(if (opts.tone == .failure or opts.tone == .warning) .alert else .status);
            try box.setName(opts.title);
            try box.glyph(.mark, if (opts.tone == .warning or opts.tone == .failure) .warning else if (opts.tone == .success) .check else .info, .{ .color = .theme(toneColor(opts.tone)) });
            var texts = try box.column(.texts, .{ .gap = 2, .flex_grow = 1, .flex_shrink = 1, .flex_basis = .{ .px = 0 } });
            try texts.label(.title, opts.title, .{ .font_size = 14, .weight = 600, .wrap = .word });
            if (opts.body.len > 0) try texts.label(.body, opts.body, .{ .font_size = 13, .wrap = .word, .color = .theme(.muted) });
            // The buttons keep their size; the text wraps instead.
            var end = try box.row(.end, .{ .gap = 4, .align_items = .center, .flex_shrink = 0 });
            end.setRole(.none);
            if (opts.action_label.len > 0) try end.button(.act, .{ .label = opts.action_label, .variant = .quiet, .height = .{ .px = 30 }, .font_size = 13, .activate = opts.action });
            if (opts.dismiss) |d| try end.iconButton(.close, .{ .glyph = .close, .accessible_name = "Close", .size = 28, .activate = d });
        }

        /// A round picture of a person, or their initials.
        pub fn avatar(self: *Self, key: anytype, opts: AvatarOptions) !void {
            var circle = try self.panel(key, .{
                .width = .{ .px = opts.size },
                .height = .{ .px = opts.size },
                .flex_shrink = 0,
                .corner_radius = opts.size * 0.5,
                .clip = .rounded,
                .clip_radius = opts.size * 0.5,
                .align_items = .center,
                .justify_content = .center,
                .margin = opts.margin,
                .background = opts.color orelse .val(colorForName(opts.name)),
            });
            circle.setRole(.image);
            try circle.setName(opts.name);
            if (opts.picture) |p| {
                try circle.image(.picture, p, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .fit = .cover, .pointer_transparent = true });
                return;
            }
            var buf: [8]u8 = undefined;
            try circle.label(.initials, initials(&buf, opts.name), .{ .font_size = @round(opts.size * 0.4), .weight = 600, .color = .val(.white), .pointer_transparent = true });
        }

        /// A raised box that groups related content, with an optional title.
        /// Returns where to put the content.
        pub fn card(self: *Self, key: anytype, opts: CardOptions(Action)) !Self {
            var o = opts.container;
            if (o.background == null) o.background = .theme(.surface);
            if (o.border_color == null) o.border_color = .theme(if (opts.selected) .accent else .border);
            if (o.border_width == 0) o.border_width = if (opts.selected) 2 else 1;
            if (o.corner_radius == 0) o.corner_radius = 12;
            var box = if (opts.activate != null) blk: {
                o.states = .{ .hover = .{ .background = .theme(.surface_raised) }, .pressed = .{ .background = .theme(.surface_raised) } };
                if (o.transition_ms == 0) o.transition_ms = 90;
                break :blk try self.interactive(key, o, .{ .accessible_name = opts.accessible_name orelse opts.title, .selected = .val(opts.selected), .activate = opts.activate });
            } else try self.column(key, o);
            if (opts.activate == null) {
                box.setRole(.region);
                if (opts.accessible_name orelse if (opts.title.len > 0) opts.title else null) |n| try box.setName(n);
            }
            if (opts.title.len > 0 or opts.subtitle.len > 0) {
                var head = try box.column(.head, .{ .gap = 2, .pointer_transparent = opts.activate != null });
                if (opts.title.len > 0) try head.heading(.title, opts.title, .{ .font_size = 16, .weight = 600, .wrap = .word, .pointer_transparent = true });
                if (opts.subtitle.len > 0) try head.label(.subtitle, opts.subtitle, .{ .font_size = 13, .wrap = .word, .color = .theme(.muted), .pointer_transparent = true });
            }
            return box;
        }

        /// What a list or page shows while it has nothing in it.
        pub fn emptyState(self: *Self, key: anytype, opts: EmptyStateOptions(Action)) !void {
            var box = try self.column(key, opts.container);
            box.setRole(.status);
            try box.setName(opts.title);
            if (opts.glyph) |g| try box.glyph(.glyph, g, .{ .size = 40, .color = .theme(.muted), .margin = .{ .bottom = 4 } });
            try box.label(.title, opts.title, .{ .font_size = 17, .weight = 600, .wrap = .word, .text_align = .center });
            if (opts.body.len > 0) try box.label(.body, opts.body, .{ .wrap = .word, .text_align = .center, .color = .theme(.muted), .max_width = .{ .px = 420 } });
            if (opts.action_label.len > 0) try box.button(.act, .{ .label = opts.action_label, .margin = .{ .top = 8 }, .activate = opts.action });
        }

        /// Where the user is, from the top down. Every level but the last is a link.
        pub fn breadcrumb(self: *Self, key: anytype, opts: BreadcrumbOptions(Action)) !void {
            var trail = try self.row(key, .{ .gap = 4, .align_items = .center, .flex_wrap = .wrap });
            try trail.setName(opts.accessible_name);
            try trail.arrowKeys(.horizontal);
            for (opts.items, 0..) |item, i| {
                if (i > 0) try trail.glyph(@as(u64, i) << 32, .chevron_right, .{ .size = 14, .color = .theme(.muted) });
                if (i + 1 < opts.items.len) {
                    try trail.link(i, item, .{ .activate = filled(opts.navigate, i) });
                } else {
                    try trail.label(i, item, .{ .weight = 600, .accessible_name = item });
                    // Screen readers say this is where the user is.
                    trail.staged.nodes.items[trail.lastIndex().?].selected = true;
                }
            }
        }

        /// Buttons to move between pages: Previous, the pages near this one, Next.
        pub fn pagination(self: *Self, key: anytype, opts: PaginationOptions(Action)) !void {
            var bar = try self.row(key, .{ .gap = 4, .align_items = .center });
            try bar.setName(opts.accessible_name);
            try bar.arrowKeys(.horizontal);
            const last = opts.count -| 1;
            try bar.iconButton(.previous, .{ .glyph = .chevron_left, .accessible_name = "Previous page", .enabled = .val(opts.page > 0), .activate = if (opts.page > 0) filled(opts.change, opts.page - 1) else null });
            var slots: [16]?usize = undefined;
            var gap: u32 = 0;
            for (pageSlots(&slots, opts.page, opts.count, opts.around)) |slot| {
                const p = slot orelse {
                    try bar.label((@as(u64, 1) << 40) + gap, "…", .{ .color = .theme(.muted), .width = .{ .px = 20 }, .text_align = .center });
                    gap += 1;
                    continue;
                };
                const here = p == opts.page;
                var num: [24]u8 = undefined;
                var name: [32]u8 = undefined;
                try bar.button(p, .{
                    .label = std.fmt.bufPrint(&num, "{d}", .{p + 1}) catch "",
                    .accessible_name = std.fmt.bufPrint(&name, "Page {d}", .{p + 1}) catch "",
                    .variant = if (here) .primary else .bare,
                    .min_width = .{ .px = 32 },
                    .height = .{ .px = 32 },
                    .font_size = 14,
                    .selected = .val(here),
                    .activate = if (here) null else filled(opts.change, p),
                });
            }
            try bar.iconButton(.next, .{ .glyph = .chevron_right, .accessible_name = "Next page", .enabled = .val(opts.page < last), .activate = if (opts.page < last) filled(opts.change, opts.page + 1) else null });
        }

        /// The steps of a task in order, with those done ticked off.
        pub fn stepper(self: *Self, key: anytype, opts: StepperOptions(Action)) !void {
            const across = opts.axis == .horizontal;
            var box = if (across) try self.row(key, .{ .gap = 8, .align_items = .center }) else try self.column(key, .{ .gap = 4 });
            box.setRole(.list);
            try box.setName(opts.accessible_name);
            try box.arrowKeys(if (across) .horizontal else .vertical);
            for (opts.steps, 0..) |step, i| {
                const done = i < opts.current;
                const here = i == opts.current;
                if (i > 0) _ = try box.panel(@as(u64, i) << 32, .{
                    .width = if (across) .{ .px = 24 } else .{ .px = 2 },
                    .height = if (across) .{ .px = 2 } else .{ .px = 16 },
                    .margin = if (across) null else .{ .left = 13 },
                    .flex_grow = if (across) 1 else 0,
                    .background = .theme(if (done or here) .accent else .border),
                });
                var w = try box.interactive(i, .{ .gap = 8, .align_items = .center, .corner_radius = 6, .padding = .symmetric(2, 2) }, .{
                    .accessible_name = step,
                    .selected = .val(here),
                    .focusable = opts.change != null and (done or here),
                    .enabled = .val(done or here or opts.change == null),
                    .activate = if (done or here) filled(opts.change, i) else null,
                });
                w.setRole(.list_item);
                nodeOf(&box, w.parent_index).checked = done;
                var face = try w.row(.face, .{ .gap = 8, .align_items = .center, .pointer_transparent = true });
                var dot = try face.panel(.dot, .{
                    .width = .{ .px = 28 },
                    .height = .{ .px = 28 },
                    .flex_shrink = 0,
                    .corner_radius = 14,
                    .align_items = .center,
                    .justify_content = .center,
                    .border_width = if (done or here) 0 else 1,
                    .border_color = .theme(.border),
                    .background = .theme(if (done or here) .accent else .surface),
                    .pointer_transparent = true,
                });
                if (done) {
                    try dot.glyph(.mark, .check, .{ .size = 16, .color = .theme(.background) });
                } else {
                    var num: [24]u8 = undefined;
                    try dot.label(.num, std.fmt.bufPrint(&num, "{d}", .{i + 1}) catch "", .{ .font_size = 13, .weight = 600, .color = .theme(if (here) .background else .muted), .pointer_transparent = true });
                }
                try face.label(.text, step, .{ .weight = if (here) 600 else 400, .color = .theme(if (done or here) .foreground else .muted), .pointer_transparent = true });
            }
        }

        /// A slider with two thumbs, for a range such as a price from and to.
        /// Each thumb is a slider of its own for the keyboard and screen readers.
        pub fn rangeSlider(self: *Self, key: anytype, opts: RangeSliderOptions(Action)) !void {
            const span = @max(opts.max - opts.min, 1e-6);
            const lo = std.math.clamp(@min(opts.low, opts.high), opts.min, opts.max);
            const hi = std.math.clamp(@max(opts.low, opts.high), opts.min, opts.max);
            const lo_t = (lo - opts.min) / span;
            const hi_t = (hi - opts.min) / span;
            var outer = try self.interactive(key, .{
                .width = opts.width,
                .flex_grow = opts.flex_grow,
                .margin = opts.margin,
                .height = .{ .px = 28 },
                // Something painted, so a press on the bare track finds it.
                .background = .val(.transparent),
            }, .{ .accessible_name = opts.accessible_name, .focusable = false, .enabled = .val(opts.enabled) });
            outer.setRole(.group);
            const target = pathOf(self, outer.parent_index);
            try react(self, outer.parent_index, .on_drag, .range_track, target, 0);
            // The thumbs' row holds the whole range, which the runtime reads
            // to turn a pointer position into a value.
            var box = try outer.row(.line, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .align_items = .center, .pointer_transparent = true });
            box.setRole(.none);
            inline for (.{ .slider_min, .slider_max, .slider_step }, .{ opts.min, opts.max, opts.step }) |tag, v| {
                try box.addLateProp(box.parent_index, .{ .tag = tag, .value = .{ .f32_val = v } });
            }
            const half = thumb_size * 0.5;
            const on = opts.enabled;
            // The whole track, behind the thumbs.
            _ = try box.panel(.track, .{
                .position = .absolute,
                .inset = .{ .left = half, .right = half, .top = 12 },
                .height = .{ .px = 4 },
                .corner_radius = 2,
                .background = .theme(.track),
                .pointer_transparent = true,
            });
            // Segments grow in proportion to the values, so each thumb sits at
            // its value along what the two thumbs leave of the width.
            _ = try box.panel(.before, .{ .flex_grow = lo_t, .flex_basis = .{ .px = 0 }, .flex_shrink = 1, .pointer_transparent = true });
            try rangeThumb(&box, 0, target, lo, opts.min, hi - opts.min_gap, opts, on);
            _ = try box.panel(.fill, .{ .flex_grow = hi_t - lo_t, .flex_basis = .{ .px = 0 }, .flex_shrink = 1, .height = .{ .px = 4 }, .background = .theme(if (on) .accent else .disabled), .pointer_transparent = true });
            try rangeThumb(&box, 1, target, hi, lo + opts.min_gap, opts.max, opts, on);
            _ = try box.panel(.after, .{ .flex_grow = 1 - hi_t, .flex_basis = .{ .px = 0 }, .flex_shrink = 1, .pointer_transparent = true });
        }

        fn rangeThumb(box: *Self, comptime which: u1, target: widget.PathId, value: f32, least: f32, most: f32, opts: RangeSliderOptions(Action), on: bool) !void {
            const w = try box.interactive(@as([]const u8, if (which == 0) "low" else "high"), .{
                .width = .{ .px = thumb_size },
                .height = .{ .px = thumb_size },
                .flex_shrink = 0,
                .corner_radius = thumb_size * 0.5,
                .border_width = 2,
                .border_color = .theme(if (on) .accent else .disabled),
                .background = .theme(.surface),
                .states = .{ .hover = .{ .background = .theme(.surface_raised) }, .focused = .{ .border = .theme(.focus_ring) }, .pressed = .{ .background = .theme(.accent) } },
                .cursor = .grab,
                .transition_ms = 90,
            }, .{ .accessible_name = if (which == 0) opts.low_name else opts.high_name, .enabled = .val(on) });
            const idx = w.parent_index;
            nodeOf(box, idx).role = .slider;
            inline for (.{ .slider_value, .slider_min, .slider_max, .slider_step }, .{ value, least, @max(least, most), opts.step }) |tag, v| {
                try box.addLateProp(idx, .{ .tag = tag, .value = .{ .f32_val = v } });
            }
            try react(box, idx, .on_drag, .thumb, target, which);
            if (opts.change) |h| try box.recordAction(idx, .value_change, h.action);
        }

        /// A row of tabs with the chosen one shown, and the panel under it for
        /// its content. Tab reaches the row once; the arrow keys move along it.
        pub fn tabBar(self: *Self, key: anytype, opts: TabBarOptions(Action)) !Self {
            var box = try self.column(key, .{ .gap = 8 });
            var row = try box.tabsWith(.tabs, opts.container, .{ .choose = opts.follow_focus });
            if (opts.accessible_name.len > 0) try row.setName(opts.accessible_name);
            for (opts.tabs, 0..) |t, i| try row.tab(i, .{ .label = t, .selected = .val(i == opts.selected), .activate = filled(opts.change, i) });
            var body = try box.column(.panel, .{ .gap = 8 });
            body.setRole(.region);
            if (opts.selected < opts.tabs.len) try body.setName(opts.tabs[opts.selected]);
            return body;
        }

        /// A list whose items can be dragged to another place in it, or to
        /// another zone of the same group, with a line showing where they
        /// will land. Every row added directly to it is an item. From the
        /// keyboard, Alt and the arrow keys along it move the focused item one
        /// place; with Shift too, to the zone before or after.
        pub fn dropZone(self: *Self, key: anytype, opts: DropZoneOptions(Action)) !Self {
            var w = if (opts.axis == .vertical) try self.column(key, opts.container) else try self.row(key, opts.container);
            w.setRole(.list);
            if (opts.accessible_name.len > 0) try w.setName(opts.accessible_name);
            try w.arrowKeys(if (opts.axis == .vertical) .vertical else .horizontal);
            try w.addLateProp(w.parent_index, .{ .tag = .drop_zone, .value = .{ .int_val = (ZoneSpec{ .id = opts.id, .group = opts.group, .axis = opts.axis }).pack() } });
            if (opts.multi_select) try w.addLateProp(w.parent_index, .{ .tag = .multi_select, .value = .{ .bool_val = true } });
            if (opts.move) |h| try w.recordAction(w.parent_index, .value_change, h.action);
            return w;
        }

        /// Minimise, maximise and close buttons for a window that draws its
        /// own frame. They act on the window the view is in.
        pub fn windowControls(self: *Self, key: anytype, opts: WindowControlsOptions) !void {
            var row = try self.row(key, .{ .align_items = .center, .flex_shrink = 0 });
            row.setRole(.group);
            try row.setName("Window");
            const Item = struct { key: []const u8, glyph: widget.Glyph, name: []const u8, chrome: widget.Chrome, shown: bool };
            const items = [_]Item{
                .{ .key = "minimize", .glyph = .minus, .name = "Minimise", .chrome = .minimize, .shown = opts.minimize },
                .{ .key = "maximize", .glyph = if (opts.maximized) .restore else .square, .name = if (opts.maximized) "Restore" else "Maximise", .chrome = .maximize, .shown = opts.maximize },
                .{ .key = "close", .glyph = .close, .name = "Close", .chrome = .close, .shown = true },
            };
            for (items) |it| {
                if (!it.shown) continue;
                const closing = it.chrome == .close;
                try row.button(it.key, .{
                    .label = "",
                    .accessible_name = it.name,
                    .variant = .bare,
                    .width = .{ .px = opts.width },
                    .height = .{ .px = opts.height },
                    .corner_radius = 0,
                    .style = .{ .states = .{
                        .hover = .{ .background = .theme(if (closing) .danger else .surface_raised), .foreground = if (closing) .val(.white) else null },
                        .pressed = .{ .background = .theme(if (closing) .danger else .border) },
                    } },
                });
                const at = row.lastIndex().?;
                try row.addLateProp(at, .{ .tag = .glyph, .value = .{ .glyph_val = it.glyph } });
                try row.addLateProp(at, .{ .tag = .window_chrome, .value = .{ .u32_val = @backingInt(it.chrome) } });
                try react(&row, at, .on_activate, .window, 0, @backingInt(it.chrome));
            }
        }

        /// A title bar for a window that draws its own frame: drag it to move
        /// the window, double click to maximise, the title, and the window
        /// buttons. Returns the room between title and buttons for the app's
        /// own controls, which keep working.
        pub fn titleBar(self: *Self, key: anytype, opts: TitleBarOptions) !Self {
            var o = opts.container;
            o.height = .{ .px = opts.height };
            o.flex_shrink = 0;
            o.align_items = .center;
            o.window_drag = true;
            if (o.background == null) o.background = .theme(.surface);
            var bar = try self.row(key, o);
            bar.setRole(.toolbar);
            if (opts.title.len > 0) {
                try bar.setName(opts.title);
                try bar.label(.title, opts.title, .{ .weight = 600, .font_size = 14, .overflow = .ellipsis, .pointer_transparent = true });
            }
            const room = try bar.row(.room, .{ .flex_grow = 1, .flex_shrink = 1, .align_items = .center, .gap = 8, .height = .{ .percent = 1 } });
            if (opts.controls) try bar.windowControls(.controls, .{ .maximized = opts.maximized, .height = opts.height });
            return room;
        }

        /// A ring that fills as work gets done, or turns while nobody knows how long.
        pub fn progressRing(self: *Self, key: anytype, opts: ProgressRingOptions) !void {
            try self.icon(key, 0, .{
                .name = opts.accessible_name,
                .decorative = false,
                .tint = opts.color orelse .theme(.accent),
                .width = .{ .px = opts.size },
                .height = .{ .px = opts.size },
                .margin = opts.margin,
            });
            const idx = self.lastIndex().?;
            nodeOf(self, idx).role = .progressbar;
            nodeOf(self, idx).busy = opts.value == null;
            try self.addLateProp(idx, .{ .tag = .ring_value, .value = .{ .f32_val = if (opts.value) |v| std.math.clamp(v, 0, 1) else -1 } });
            if (opts.value) |v| try self.addLateProp(idx, .{ .tag = .progress_value, .value = .{ .f32_val = std.math.clamp(v, 0, 1) } });
            try self.addLateProp(idx, .{ .tag = .flex_shrink, .value = .{ .f32_val = 0 } });
        }

        /// A panel that slides in from an edge of the window, such as settings
        /// or details. Call it while the app wants it shown.
        pub fn sheet(self: *Self, key: anytype, opts: SheetOptions(Action)) !Self {
            const across = opts.side == .left or opts.side == .right;
            var o = opts.container;
            if (o.background == null) o.background = .theme(.surface);
            if (o.border_color == null) o.border_color = .theme(.border);
            if (o.border_width == 0) o.border_width = 1;
            if (o.shadow_radius == 0) o.shadow_radius = 24;
            if (across) {
                o.width = o.width orelse .{ .px = opts.size };
                o.height = o.height orelse .{ .percent = 1 };
                // Without its own, the runtime keeps a margin free above and below.
                o.max_height = o.max_height orelse .{ .percent = 1 };
            } else {
                o.height = o.height orelse .{ .px = opts.size };
                o.width = o.width orelse .{ .percent = 1 };
            }
            const away: f32 = switch (opts.side) {
                .left, .top => -opts.size,
                .right, .bottom => opts.size,
            };
            o.enter = .{ .opacity = 1, .x = if (across) away else 0, .y = if (across) 0 else away, .duration_ms = 220 };
            o.exit = .{ .opacity = 1, .x = if (across) away else 0, .y = if (across) 0 else away, .duration_ms = 180 };
            const closable = opts.dismiss != null;
            var w = try self.floating(key, o, .{
                .anchor = .window,
                .side = opts.side,
                .alignment = .start,
                .gap = 0,
                .flags = .{
                    .modal = opts.modal,
                    .scrim = opts.modal,
                    .escape = closable,
                    .outside_click = closable and opts.modal,
                    .takes_focus = true,
                    .restore_focus = opts.restore_focus,
                },
            }, opts.dismiss);
            if (opts.accessible_name.len > 0) try w.setName(opts.accessible_name);
            if (opts.initial_focus) |f| try focusFirst(&w, f);
            return w;
        }

        /// Give focus to the control with `key`, anywhere under this floating
        /// surface, when it opens.
        pub fn focusFirst(self: *Self, key: anytype) !void {
            const hash = ids.normalizeKey(key).hashOf();
            try self.addLateProp(self.parent_index, .{ .tag = .initial_focus, .value = .{ .int_val = @bitCast(hash) } });
        }

        /// A key as printed on the keyboard, such as "Ctrl".
        pub fn keyHint(self: *Self, key: anytype, text: []const u8) !void {
            var w = try self.row(key, .{ .padding = .symmetric(6, 2), .corner_radius = 4, .border_width = 1, .border_color = .theme(.border), .background = .theme(.surface_raised), .align_self = .start });
            try w.label(.text, text, .{ .font_size = 12, .color = .theme(.muted) });
        }
    };
}

test "initials, page slots and name colours" {
    var b: [8]u8 = undefined;
    try std.testing.expectEqualStrings("AL", initials(&b, "ada lovelace"));
    try std.testing.expectEqualStrings("G", initials(&b, "Grace"));
    try std.testing.expectEqualStrings("JD", initials(&b, "  jean-paul  de  dupont "));
    try std.testing.expectEqualStrings("ÉZ", initials(&b, "Émile Zola"));
    try std.testing.expectEqualStrings("", initials(&b, "   "));
    var slots: [16]?usize = undefined;
    const got = pageSlots(&slots, 9, 20, 1);
    const want = [_]?usize{ 0, null, 8, 9, 10, null, 19 };
    try std.testing.expectEqualSlices(?usize, &want, got);
    // A gap of one page shows that page.
    const near = pageSlots(&slots, 3, 20, 1);
    try std.testing.expectEqualSlices(?usize, &.{ 0, 1, 2, 3, 4, null, 19 }, near);
    try std.testing.expectEqual(@as(usize, 0), pageSlots(&slots, 0, 0, 1).len);
    try std.testing.expectEqualSlices(?usize, &.{0}, pageSlots(&slots, 0, 1, 1));
    try std.testing.expect(colorForName("Ada").eql(colorForName("Ada")));
}

test "a selection follows plain, Ctrl, Shift and all choices" {
    const al = std.testing.allocator;
    var sel: Selection = .{};
    defer sel.deinit(al);
    try sel.apply(al, .{ .index = 2, .mode = .replace }, 10);
    try std.testing.expect(sel.contains(2) and sel.count() == 1);
    try sel.apply(al, .{ .index = 5, .mode = .toggle }, 10);
    try std.testing.expect(sel.contains(2) and sel.contains(5) and sel.count() == 2);
    // Shift stretches from the last row chosen without it.
    try sel.apply(al, .{ .index = 8, .mode = .extend }, 10);
    try std.testing.expectEqual(@as(usize, 4), sel.count());
    try std.testing.expect(sel.contains(5) and sel.contains(8) and !sel.contains(2));
    try sel.apply(al, .{ .index = 3, .mode = .extend }, 10);
    try std.testing.expect(sel.contains(3) and sel.contains(5) and !sel.contains(8));
    try sel.apply(al, .{ .index = 5, .mode = .toggle }, 10);
    try std.testing.expect(!sel.contains(5));
    try sel.apply(al, .{ .index = 0, .mode = .all }, 10);
    try std.testing.expectEqual(@as(usize, 10), sel.count());
    // Fewer rows than before: the choice shrinks with them.
    try sel.apply(al, .{ .index = 9, .mode = .replace }, 4);
    try std.testing.expect(sel.contains(3) and sel.count() == 1);
    try sel.apply(al, .{ .index = 0, .mode = .replace }, 0);
    try std.testing.expectEqual(@as(usize, 0), sel.count());
}

test "a drop move carries an item within a list and between lists" {
    const al = std.testing.allocator;
    var todo: std.ArrayList(u8) = .empty;
    defer todo.deinit(al);
    var done: std.ArrayList(u8) = .empty;
    defer done.deinit(al);
    try todo.appendSlice(al, "abcd");
    try done.appendSlice(al, "x");
    const lists = [_]*std.ArrayList(u8){ &todo, &done };
    try (DropMove{ .from_list = 0, .from = 0, .to_list = 0, .to = 2 }).apply(u8, al, &lists);
    try std.testing.expectEqualStrings("bcad", todo.items);
    try (DropMove{ .from_list = 0, .from = 3, .to_list = 1, .to = 0 }).apply(u8, al, &lists);
    try std.testing.expectEqualStrings("bca", todo.items);
    try std.testing.expectEqualStrings("dx", done.items);
    try (DropMove{ .from_list = 1, .from = 1, .to_list = 0, .to = 99 }).apply(u8, al, &lists);
    try std.testing.expectEqualStrings("bcax", todo.items);
    try std.testing.expectError(error.NoSuchItem, (DropMove{ .from_list = 1, .from = 5, .to_list = 0, .to = 0 }).apply(u8, al, &lists));
    try std.testing.expectError(error.NoSuchList, (DropMove{ .from_list = 4, .from = 0, .to_list = 0, .to = 0 }).apply(u8, al, &lists));
    const spec: ZoneSpec = .{ .id = 70000, .group = 513, .axis = .horizontal };
    try std.testing.expectEqual(spec, ZoneSpec.unpack(spec.pack()));
}

test "table stripes differ from the rows and the surface in both built-in themes" {
    var reg = @import("style_tokens.zig").ThemeRegistry.init(std.testing.allocator);
    defer reg.deinit();
    const bt = @import("style_tokens.zig").builtin_tokens;
    for ([_]ids.ThemeId{ try reg.publishDark(), try reg.publishLight() }) |id| {
        const t = reg.get(id).?;
        const stripe = t.getColor(bt.stripe).?;
        try std.testing.expect(!stripe.eql(t.getColor(bt.surface).?));
        try std.testing.expect(!stripe.eql(t.getColor(bt.background).?));
    }
}

test "dates convert both ways and know their weekday" {
    const d: Date = .{ .year = 2026, .month = 12, .day = 30 };
    try std.testing.expectEqual(@as(u8, 2), d.weekday());
    try std.testing.expect(Date.fromDays(d.toDays()).eql(d));
    try std.testing.expectEqual(@as(i64, 0), (Date{ .year = 1970, .month = 1, .day = 1 }).toDays());
    try std.testing.expect((Date{ .year = 2024, .month = 2, .day = 28 }).addDays(2).eql(.{ .year = 2024, .month = 3, .day = 1 }));
    try std.testing.expectEqual(@as(u8, 29), Date.daysInMonth(2000, 2));
    try std.testing.expectEqual(@as(u8, 28), Date.daysInMonth(1900, 2));
    try std.testing.expect(Date.fromUnix(-1, 0).eql(.{ .year = 1969, .month = 12, .day = 31 }));
    var buf: [16]u8 = undefined;
    try std.testing.expectEqualStrings("2026-12-30", try std.fmt.bufPrint(&buf, "{f}", .{d}));
}

test "one channel of a colour changes and the others stay" {
    const c = Rgba.init(0.8, 0.2, 0.2, 0.5);
    const a = withChannel(c, .alpha, 1);
    try std.testing.expect(a.r == c.r and a.a == 1);
    const h = withChannel(c, .hue, 1.0 / 3.0);
    try std.testing.expect(h.g > 0.79 and h.r < 0.21 and h.a == 0.5);
}

const TestAction = union(enum) {
    pick: usize,
    text: []const u8,
    number: f64,
    day: Date,
    colour: Rgba,
    span: Range,
    choose: SelectEvent,
    width: ColumnWidth,
    moved: DropMove,
    go,
    stop: u32,
    back,
    pointer: view.PointerInfo,
    key: view.KeyInfo,
    range: @import("virtual_list.zig").ListRange,
};

fn testCell(_: *u8, v: *view.View(TestAction), row: usize, col: usize) anyerror!void {
    try v.label(.t, if (row == 0) "Head" else if (col == 0) "Side" else "Cell", .{});
}

fn testFits(_: *u8, v: *view.View(TestAction), layout: usize) anyerror!void {
    _ = if (layout == 0) try v.column(.box, .{}) else try v.row(.box, .{});
}

fn testMessage(_: *u8, v: *view.View(TestAction), i: usize) anyerror!void {
    try v.label(i, "Message", .{ .wrap = .word });
}

fn testRow(_: *u8, v: *view.View(TestAction), i: usize) anyerror!void {
    var r = try v.tableRow(i, .{ .columns = &.{ .{ .title = "Name" }, .{ .title = "Size", .width = .{ .px = 80 } } }, .index = i, .striped = true, .activate = .go, .select = .to(.choose) });
    try r.text("a");
    try r.text("b");
}

/// Every widget once, with everything open that `store` says is.
fn testBuild(v: *view.View(TestAction)) !void {
    var ctx: u8 = 0;
    var moving = try v.interactive(.moving, .{
        .animate = .{ .curve = .bouncy, .size = true },
        .exit = (view.Exit{ .y = 8 }).staggered(1, 3, .{}),
        .enter = (view.Enter{ .y = 8 }).staggered(1, 3, .{ .origin = .center }),
        .animate_layout = .snappy,
        .transition_key = "card",
        .drag = .{ .axis = .x, .min = 0, .max = 200, .stops = &.{ 0, 100, 200 } },
        .loop = .{ .channel = .opacity, .from = 0.5, .to = 1, .wave = .sine },
    }, .{ .accessible_name = "Card", .drag_settled = .to(.stop) });
    try moving.label(.title, "Card", .{ .animate = .{}, .exit = .{} });
    try moving.button(.go, .{ .label = "Go", .animate = .{ .curve = .quick }, .enter = .{}, .exit = .{} });
    var kinetic = try v.scroll(.kinetic, .{ .scroll_motion = .{ .snap = .children } });
    try kinetic.particles(.sparks, .{ .burst = 12, .rate = 0 });
    var bar = try v.menuBar(.bar, .{});
    if (try bar.menu(.file, .{ .label = "File" })) |menu| {
        var m = menu;
        try m.menuHeading(.head, "Recent");
        try m.menuItem(.open, .{ .label = "Open", .shortcut = "Ctrl+O", .activate = .go });
        try m.menuDivider(.line);
        if (try m.submenu(.more, .{ .label = "More" })) |s| {
            var sub = s;
            try sub.menuItem(.wrap, .{ .label = "Wrap", .checked = true, .keep_open = true });
        }
    }
    try v.button(.filters, .{ .label = "Filters" });
    if (try v.popover(.panel, .{ .accessible_name = "Filters" })) |p| {
        var w = p;
        try w.label(.text, "Inside", .{});
    }
    if (try v.contextMenu(.context, .{})) |m| {
        var w = m;
        try w.menuItem(.copy, .{ .label = "Copy" });
    }
    try v.select(.size, .{ .options = &.{ "Small", "Large" }, .selected = 1, .change = .to(.pick) });
    try v.autocomplete(.city, .{ .options = &.{ "Oslo", "Osaka" }, .value = "Os", .selected = 1, .change = .to(.text), .choose = .to(.pick), .submit = .go });
    if (try v.disclosure(.details, .{ .title = "Details", .initially_open = true })) |b| {
        var w = b;
        try w.label(.text, "Shown", .{});
    }
    var panes = try v.split(.panes, .{});
    try panes.first.label(.a, "a", .{});
    try panes.second.label(.b, "b", .{});
    try v.segmented(.range, .{ .options = &.{ "Day", "Week" }, .change = .to(.pick) });
    try v.spinner(.busy, .{});
    try v.searchField(.search, .{ .value = "x", .change = .to(.text) });
    try v.numberField(.count, .{ .value = 2, .min = 0, .max = 9, .change = .to(.number) });
    try v.link(.link, "Read more", .{ .activate = .go });
    try v.link(.site, "ziglang.org", .{ .url = "https://ziglang.org/" });
    var tree = try v.tree(.tree, .{});
    if (try tree.treeItem(.root, .{ .label = "Root", .expandable = true, .initially_open = true, .activate = .go })) |u| {
        var under = u;
        _ = try under.treeItem(.leaf, .{ .label = "Leaf" });
    }
    try v.table(.table, .{
        .columns = &.{ .{ .title = "Name", .sortable = true }, .{ .title = "Size", .width = .{ .px = 80 } } },
        .count = 3,
        .sort = .{ .column = 0 },
        .sort_change = .to(.pick),
        .column_resize = .to(.width),
        .column_move = .to(.moved),
        .multi_select = true,
    }, &ctx, testRow);
    var zone = try v.dropZone(.todo, .{ .id = 1, .group = 2, .accessible_name = "To do", .move = .to(.moved) });
    try zone.listItem(.first, .{ .label = "First" });
    _ = try zone.card(.tile, .{ .title = "Tile", .activate = .go });
    try zone.selects(1, .to(.choose));
    var items = try v.list(.items, .{ .multi_select = true });
    try items.listItem(0, .{ .label = "One", .detail = "1 KB", .glyph = .copy, .index = 0, .selected = true, .select = .to(.choose), .activate = .go });
    try testRow(&ctx, v, 1);
    try v.calendar(.month, .{ .value = .{ .year = 2026, .month = 2, .day = 3 }, .change = .to(.day) });
    try v.datePicker(.date, .{ .calendar = .{ .change = .to(.day) } });
    try v.colorPicker(.paint, .{ .value = .init(1, 0, 0, 1), .alpha = true, .swatches = &.{.black}, .change = .to(.colour) });
    var field = try v.formField(.name, .{ .label = "Name", .problem = "Required", .required = true });
    try field.textField(.value, .{});
    try v.keyHint(.key, "Ctrl");
    try v.richText(.para, &.{ .{ .text = "See " }, .{ .text = "the docs", .weight = 700, .underline = true, .link = "docs" } }, .{ .link = .to(.text), .selectable = true, .features = &.{.{ .tag = "liga".*, .value = 0 }} });
    try v.label(.figures, "0123", .{ .selectable = true, .features = &.{.{ .tag = "tnum".* }}, .variations = &.{.{ .tag = "wght".*, .value = 450 }} });
    try v.textArea(.notes, .{ .placeholder = "Notes", .rows = 3, .tab_inserts = true, .value = "a\nb", .change = .to(.text), .submit = .go });
    try v.confirm(.ask, .{ .title = "Delete?", .message = "This cannot be undone.", .danger = true, .confirm = .go, .cancel = .back, .initial_focus = .cancel });
    try v.toggleButton(.bold, .{ .label = "Bold", .glyph = .check, .pressed = true, .activate = .go });
    try v.radioGroup(.size_group, .{ .options = &.{ "S", "M", "L" }, .selected = 1, .axis = .horizontal, .change = .to(.pick) });
    try v.banner(.offline, .{ .tone = .warning, .title = "Offline", .body = "Changes are kept here.", .action_label = "Retry", .action = .go, .dismiss = .back });
    try v.avatar(.who, .{ .name = "Ada Lovelace" });
    try v.avatar(.pic, .{ .name = "Grace", .picture = .{ .texture = 7 } });
    var c = try v.card(.card, .{ .title = "Title", .subtitle = "Sub", .activate = .go });
    try c.label(.body, "Body", .{});
    _ = try v.card(.plain_card, .{ .title = "Plain" });
    try v.emptyState(.empty, .{ .title = "Nothing here", .body = "Add something.", .action_label = "Add", .action = .go });
    try v.breadcrumb(.trail, .{ .items = &.{ "Home", "Docs", "Page" }, .navigate = .to(.pick) });
    try v.pagination(.pages, .{ .page = 4, .count = 20, .change = .to(.pick) });
    try v.stepper(.steps, .{ .steps = &.{ "Cart", "Address", "Pay" }, .current = 1, .change = .to(.pick) });
    try v.stepper(.steps_down, .{ .steps = &.{ "One", "Two" }, .axis = .vertical });
    try v.rangeSlider(.price, .{ .low = 0.2, .high = 0.8, .min_gap = 0.1, .change = .to(.span) });
    var shown = try v.tabBar(.views, .{ .tabs = &.{ "One", "Two" }, .selected = 1, .change = .to(.pick) });
    try shown.label(.in_tab, "Two", .{});
    var room = try v.titleBar(.chrome_bar, .{ .title = "Gallery", .maximized = true });
    try room.button(.in_bar, .{ .label = "Share", .variant = .quiet });
    var drag_zone = try v.row(.drag_zone, .{ .window_drag = true });
    try drag_zone.label(.hint, "Drag me", .{});
    try v.progressRing(.ring, .{ .value = 0.4 });
    try v.progressRing(.ring_busy, .{});
    var side = try v.sheet(.details_sheet, .{ .side = .right, .accessible_name = "Details", .dismiss = .back, .initial_focus = "done" });
    try side.button(.done, .{ .label = "Done", .activate = .back });
    try v.command(.run_go, .{ .name = "Go", .shortcut = "Ctrl+G", .action = .go });
    // Without a command registry (a bare build) there is nothing to look up.
    v.commandItem(.go_item, .run_go) catch |err| switch (err) {
        error.UnknownCommand => {},
        else => return err,
    };
    try v.commandPalette(.palette, .{});
    // Layout, input and lists.
    var cells = try v.grid(.cells, .{ .columns = .{ .tracks = &.{ .px(80), .fr(1), .minmax(.{ .px = 40 }, .auto) } }, .auto_rows = &.{.px(20)}, .gap = 4, .row_gap = 2 });
    try cells.label(.wide, "Wide", .{});
    try cells.place(.{ .column_span = 2 });
    _ = try cells.panel(.placed, .{ .column = -2, .row = 2, .row_span = 2, .sticky = true });
    try cells.on(.{ .pointer_down = .to(.pointer), .pointer_move = .to(.pointer), .key_down = .to(.key), .keys = &.{.enter}, .prevent_pointer = true, .prevent_keys = true });
    _ = try v.interactive(.pad, .{ .direction = .rtl }, .{ .accessible_name = "Pad", .on = .{ .pointer_enter = .to(.pointer), .pointer_leave = .to(.pointer) } });
    try v.adaptive(.fits, .{ .breakpoints = &.{ 200, 400 }, .hysteresis = 4 }, &ctx, testFits);
    try v.virtualGrid(.sheet, .{ .rows = 100, .columns = 10, .sticky_rows = 1, .sticky_columns = 1, .row_heights = &.{30}, .accessible_name = "Sheet" }, &ctx, testCell);
    try v.virtualList(.chat, .{ .rows = .{ .estimated = .{ .count = 10, .height = 30 } }, .follow_end = true, .visible = .to(.range) }, &ctx, testMessage);
    _ = try v.scroll(.bars, .{ .scrollbars = .auto_hide, .smooth_wheel = true });
}

test "every widget builds, closed and open" {
    const a = std.testing.allocator;
    var g = @import("../reactive/root.zig").Graph.init(a);
    defer g.deinit();
    var store = widget.Store.init(a);
    defer store.deinit();
    var staged = descriptor.StagedTree.init(a);
    defer staged.deinit();
    staged.widgets = &store;
    var diag: @import("errors.zig").Diagnostic = .{};
    var cmds = @import("commands.zig").Registry.init(a);
    defer cmds.deinit();
    staged.commands = &cmds;

    var closed: usize = 0;
    // Opening what exists shows more to open: a menu, then its submenu.
    for (0..4) |round| {
        try staged.begin(round + 1);
        cmds.beginBuild();
        var v = view.View(TestAction).root(&staged, &g, &diag, .{});
        try testBuild(&v);
        staged.end();
        if (round == 0) closed = staged.nodes.items.len;
        for (staged.nodes.items) |n| {
            for (staged.props.items[n.props_start..][0..n.props_count]) |p| switch (p.tag) {
                .on_activate, .on_secondary, .on_text_change => switch (p.value.intent.op) {
                    .toggle, .open, .open_here, .restart => try store.setOpen(p.value.intent.target, true),
                    else => {},
                },
                else => {},
            };
        }
    }
    try std.testing.expect(staged.nodes.items.len > closed + 40);
    // Properties of a node stay together, whatever was added late.
    for (staged.nodes.items) |n| try std.testing.expect(n.props_start + n.props_count <= staged.props.items.len);
}

fn buildOnce(allocator: std.mem.Allocator, store: *widget.Store) !void {
    var g = @import("../reactive/root.zig").Graph.init(allocator);
    defer g.deinit();
    var staged = descriptor.StagedTree.init(allocator);
    defer staged.deinit();
    staged.widgets = store;
    var diag: @import("errors.zig").Diagnostic = .{};
    try staged.begin(1);
    var v = view.View(TestAction).root(&staged, &g, &diag, .{});
    try testBuild(&v);
    staged.end();
}

test "every widget, open, builds without leaking when memory runs out at any allocation" {
    const a = std.testing.allocator;
    var store = widget.Store.init(a);
    defer store.deinit();
    // Open everything first, so the build below goes through every branch.
    {
        var g = @import("../reactive/root.zig").Graph.init(a);
        defer g.deinit();
        var staged = descriptor.StagedTree.init(a);
        defer staged.deinit();
        staged.widgets = &store;
        var diag: @import("errors.zig").Diagnostic = .{};
        for (0..4) |round| {
            try staged.begin(round + 1);
            var v = view.View(TestAction).root(&staged, &g, &diag, .{});
            try testBuild(&v);
            staged.end();
            for (staged.nodes.items) |n| for (staged.props.items[n.props_start..][0..n.props_count]) |p| switch (p.tag) {
                .on_activate, .on_secondary, .on_text_change => switch (p.value.intent.op) {
                    .toggle, .open, .open_here, .restart => try store.setOpen(p.value.intent.target, true),
                    else => {},
                },
                else => {},
            };
        }
    }
    try std.testing.checkAllAllocationFailures(a, buildOnce, .{&store});
}
