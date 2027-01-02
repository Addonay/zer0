//! The controls of `UI` that choose among things or take a value. Each takes
//! one struct of options and hands the engine its own.
const std = @import("std");
const engine = @import("../ui/widgets.zig");
const ui_mod = @import("../ui/root.zig");
const Color = @import("../core/root.zig").color.Rgba;
const event_mod = @import("event.zig");
const key_mod = @import("key.zig");
const node = @import("node.zig");
const lower = @import("lower.zig");
const style_mod = @import("style.zig");
const widgets = @import("widgets.zig");

const Event = event_mod.Event;
const Style = style_mod.Style;

pub const Date = engine.Date;
/// Both ends of a `UI.rangeSlider`.
pub const Range = engine.Range;

pub fn Controls(comptime Self: type, comptime Root: type) type {
    return struct {
        const Node = node.Node;
        // As in `UI`, from `Root`: editors cannot look them up in `Self`.
        const Key = key_mod.KeyOf(Root);
        const Click = *const fn (*Root) void;
        const Handler = Self.Handler;

        fn event(ui: *Self, comptime Value: type, handler: ?Handler(Value)) ?Event {
            return ui.core.eventOf(Root, Value, ui.target, handler);
        }

        fn sends(ui: *Self, comptime Value: type, handler: ?Handler(Value)) ?ui_mod.Handler(Event, Value) {
            return lower.handler(Value, event(ui, Value, handler));
        }

        fn engineOf(
            ui: *Self,
            comptime name: []const u8,
            key: ?Key,
            look: Style,
            options: anytype,
        ) Node {
            const Widget = widgets.Engine(name, @TypeOf(options));
            return ui.core.widget(ui.keyOf(key), look, Widget{ .options = options });
        }

        pub const TabsOptions = struct {
            key: ?Key = null,
            /// What screen readers call the row of tabs.
            label: []const u8 = "",
            /// Their names, from the left.
            tabs: []const []const u8,
            /// The index of the one that is shown.
            selected: usize,
            /// The arrow keys also show the tab they reach. Turn it off when
            /// a tab takes long to show.
            follow_focus: bool = true,
            /// Called with the index of the one that was chosen.
            onChange: ?*const fn (*Root, usize) void = null,
            /// What the chosen tab shows.
            content: Node = .empty,
            style: Style = .{},
        };

        /// A row of tabs with the content of the chosen one under it.
        pub fn tabs(ui: *Self, options: TabsOptions) Node {
            return ui.core.widget(ui.keyOf(options.key), options.style, widgets.Tabs{
                .options = .{
                    .tabs = ui.core.copyAll(options.tabs),
                    .selected = options.selected,
                    .accessible_name = ui.core.copy(options.label),
                    .follow_focus = options.follow_focus,
                    .change = sends(ui, usize, options.onChange),
                },
                .content = options.content,
            });
        }

        pub const SegmentedOptions = struct {
            key: ?Key = null,
            /// What it is called, for people and for screen readers.
            label: []const u8,
            /// What there is to choose from.
            options: []const []const u8,
            /// The index of the chosen one.
            selected: usize,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// Called with the index of the one that was chosen.
            onChange: ?*const fn (*Root, usize) void = null,
            style: Style = .{},
        };

        /// A few options side by side, one of them chosen.
        pub fn segmented(ui: *Self, options: SegmentedOptions) Node {
            return engineOf(ui, "segmented", options.key, options.style, engine.SegmentedOptions(Event){
                .options = ui.core.copyAll(options.options),
                .selected = options.selected,
                .accessible_name = ui.core.copy(options.label),
                .enabled = options.enabled,
                .change = sends(ui, usize, options.onChange),
            });
        }

        pub const RadioGroupOptions = struct {
            key: ?Key = null,
            /// What it is called, for people and for screen readers.
            label: []const u8,
            /// What there is to choose from.
            options: []const []const u8,
            /// The index of the chosen one.
            selected: ?usize = null,
            /// Which way it runs.
            direction: enum { vertical, horizontal } = .vertical,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// Called with the index of the one that was chosen.
            onChange: ?*const fn (*Root, usize) void = null,
            style: Style = .{},
        };

        /// Radio buttons that belong together.
        pub fn radioGroup(ui: *Self, options: RadioGroupOptions) Node {
            return engineOf(ui, "radioGroup", options.key, options.style, engine.RadioGroupOptions(Event){
                .options = ui.core.copyAll(options.options),
                .selected = options.selected,
                .axis = switch (options.direction) {
                    .vertical => .vertical,
                    .horizontal => .horizontal,
                },
                .accessible_name = ui.core.copy(options.label),
                .enabled = options.enabled,
                .change = sends(ui, usize, options.onChange),
            });
        }

        pub const ToggleButtonOptions = struct {
            key: ?Key = null,
            /// The words on it, or what screen readers say when it has an icon.
            label: []const u8,
            /// A mark before the label.
            icon: ?node.Icon = null,
            /// Whether it is down.
            on: bool,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// The app turns its own value over.
            onClick: ?Click = null,
            style: Style = .{},
        };

        /// A button that stays pressed until it is pressed again, such as Bold.
        pub fn toggleButton(ui: *Self, options: ToggleButtonOptions) Node {
            const label = ui.core.copy(options.label);
            return engineOf(ui, "toggleButton", options.key, options.style, engine.ToggleButtonOptions(Event){
                .label = if (options.icon == null) label else "",
                .glyph = options.icon,
                .accessible_name = label,
                .pressed = options.on,
                .enabled = .val(options.enabled),
                .activate = event(ui, void, options.onClick),
            });
        }

        pub const SearchOptions = struct {
            key: ?Key = null,
            /// What it is called, for people and for screen readers.
            label: []const u8 = "Search",
            /// Shown while there is nothing in it.
            placeholder: []const u8 = "Search",
            /// The text in the field.
            value: []const u8,
            /// Called with the whole text after each edit.
            onChange: ?*const fn (*Root, []const u8) void = null,
            /// Enter.
            onSubmit: ?Click = null,
            /// Escape.
            onCancel: ?Click = null,
            style: Style = .{},
        };

        /// A field to search with, and a button that empties it.
        pub fn search(ui: *Self, options: SearchOptions) Node {
            return engineOf(ui, "searchField", options.key, options.style, engine.SearchOptions(Event){
                .placeholder = ui.core.copy(options.placeholder),
                .value = ui.core.copy(options.value),
                .accessible_name = ui.core.copy(options.label),
                .change = sends(ui, []const u8, options.onChange),
                .submit = event(ui, void, options.onSubmit),
                .cancel = event(ui, void, options.onCancel),
            });
        }

        pub const AutocompleteOptions = struct {
            key: ?Key = null,
            /// What it is called, for people and for screen readers.
            label: []const u8,
            /// What to offer for the text there is. The app decides what fits.
            options: []const []const u8,
            /// The text in the field.
            value: []const u8,
            /// The one that was chosen, if any.
            selected: ?usize = null,
            /// Shown while there is nothing in it.
            placeholder: []const u8 = "",
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// Gets the text after each edit.
            onChange: ?*const fn (*Root, []const u8) void = null,
            /// Gets the place of the option that was chosen.
            onChoose: ?*const fn (*Root, usize) void = null,
            /// Enter, when no option is marked.
            onSubmit: ?Click = null,
            style: Style = .{},
        };

        /// A text field that offers ways to finish what is being typed.
        pub fn autocomplete(ui: *Self, options: AutocompleteOptions) Node {
            return engineOf(ui, "autocomplete", options.key, options.style, engine.AutocompleteOptions(Event){
                .options = ui.core.copyAll(options.options),
                .value = ui.core.copy(options.value),
                .selected = options.selected,
                .placeholder = ui.core.copy(options.placeholder),
                .accessible_name = ui.core.copy(options.label),
                .enabled = .val(options.enabled),
                .change = sends(ui, []const u8, options.onChange),
                .choose = sends(ui, usize, options.onChoose),
                .submit = event(ui, void, options.onSubmit),
            });
        }

        pub const RangeSliderOptions = struct {
            key: ?Key = null,
            /// What it is called, for people and for screen readers.
            label: []const u8,
            /// Where the left thumb is.
            low: f32,
            /// Where the right thumb is.
            high: f32,
            /// The value at the left end.
            min: f32 = 0,
            /// The value at the right end.
            max: f32 = 1,
            /// The distance from one value to the next.
            step: f32 = 0.01,
            /// How close the two ends may come.
            min_gap: f32 = 0,
            /// What screen readers call each end.
            low_label: []const u8 = "Minimum",
            high_label: []const u8 = "Maximum",
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// Called with both ends, while one is dragged too.
            onChange: ?*const fn (*Root, Range) void = null,
            style: Style = .{},
        };

        /// A slider with two thumbs: a price from and to.
        pub fn rangeSlider(ui: *Self, options: RangeSliderOptions) Node {
            return engineOf(ui, "rangeSlider", options.key, options.style, engine.RangeSliderOptions(Event){
                .low = options.low,
                .high = options.high,
                .min = options.min,
                .max = options.max,
                .step = options.step,
                .min_gap = options.min_gap,
                .accessible_name = ui.core.copy(options.label),
                .low_name = ui.core.copy(options.low_label),
                .high_name = ui.core.copy(options.high_label),
                .enabled = options.enabled,
                .change = sends(ui, Range, options.onChange),
            });
        }

        pub const CalendarOptions = struct {
            key: ?Key = null,
            /// The chosen day.
            value: ?Date = null,
            /// Marked. The app knows what day it is.
            today: ?Date = null,
            /// Days before and after these cannot be chosen.
            min: ?Date = null,
            /// The largest it can be.
            max: ?Date = null,
            /// 0 starts the week on Monday, 6 on Sunday.
            first_weekday: u8 = 0,
            /// Called with the day that was chosen.
            onChange: ?*const fn (*Root, Date) void = null,
            style: Style = .{},
        };

        /// A month of days to choose from, with buttons for other months.
        pub fn calendar(ui: *Self, options: CalendarOptions) Node {
            return engineOf(ui, "calendar", options.key, options.style, month(ui, options));
        }

        fn month(ui: *Self, options: CalendarOptions) engine.CalendarOptions(Event) {
            return .{
                .value = options.value,
                .today = options.today,
                .min = options.min,
                .max = options.max,
                .first_weekday = options.first_weekday,
                .change = sends(ui, Date, options.onChange),
            };
        }

        pub const DatePickerOptions = struct {
            key: ?Key = null,
            /// What it is called, for people and for screen readers.
            label: []const u8,
            /// Shown while there is nothing in it.
            placeholder: []const u8 = "Pick a date",
            /// The chosen day.
            value: ?Date = null,
            /// The day to mark as today.
            today: ?Date = null,
            /// The first day that can be chosen.
            min: ?Date = null,
            /// The last day that can be chosen.
            max: ?Date = null,
            /// 0 starts the week on Monday, 6 on Sunday.
            first_weekday: u8 = 0,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// Called with the day that was chosen.
            onChange: ?*const fn (*Root, Date) void = null,
            style: Style = .{},
        };

        /// A button with the chosen day on it that opens a `calendar`.
        pub fn datePicker(ui: *Self, options: DatePickerOptions) Node {
            return engineOf(ui, "datePicker", options.key, options.style, engine.DatePickerOptions(Event){
                .calendar = month(ui, .{
                    .value = options.value,
                    .today = options.today,
                    .min = options.min,
                    .max = options.max,
                    .first_weekday = options.first_weekday,
                    .onChange = options.onChange,
                }),
                .placeholder = ui.core.copy(options.placeholder),
                .accessible_name = ui.core.copy(options.label),
                .enabled = .val(options.enabled),
            });
        }

        pub const ColorPickerOptions = struct {
            key: ?Key = null,
            /// The chosen colour.
            value: Color,
            /// Also how see-through it is.
            alpha: bool = false,
            /// Colours to choose with one press.
            swatches: []const Color = &.{},
            /// Called with the new colour, while it is dragged too.
            onChange: ?*const fn (*Root, Color) void = null,
            style: Style = .{},
        };

        /// Sliders and a field for a colour.
        pub fn colorPicker(ui: *Self, options: ColorPickerOptions) Node {
            return engineOf(ui, "colorPicker", options.key, options.style, engine.ColorPickerOptions(Event){
                .value = options.value,
                .alpha = options.alpha,
                .swatches = ui.core.slice(Color, options.swatches),
                .change = sends(ui, Color, options.onChange),
            });
        }

        pub const BreadcrumbOptions = struct {
            key: ?Key = null,
            /// What screen readers call the row.
            label: []const u8 = "Breadcrumb",
            /// From the top down. The last is where the user is.
            items: []const []const u8,
            /// Called with the index of the one that was pressed.
            onChange: ?*const fn (*Root, usize) void = null,
            style: Style = .{},
        };

        /// Where the user is, from the top down, to go back up with.
        pub fn breadcrumb(ui: *Self, options: BreadcrumbOptions) Node {
            return engineOf(ui, "breadcrumb", options.key, options.style, engine.BreadcrumbOptions(Event){
                .items = ui.core.copyAll(options.items),
                .accessible_name = ui.core.copy(options.label),
                .navigate = sends(ui, usize, options.onChange),
            });
        }

        pub const PaginationOptions = struct {
            key: ?Key = null,
            /// What screen readers call the row.
            label: []const u8 = "Pages",
            /// Counted from 0.
            page: usize,
            count: usize,
            /// How many pages to show on each side of this one.
            around: usize = 1,
            /// Called with the page that was chosen.
            onChange: ?*const fn (*Root, usize) void = null,
            style: Style = .{},
        };

        /// Buttons for the pages of something long.
        pub fn pagination(ui: *Self, options: PaginationOptions) Node {
            return engineOf(ui, "pagination", options.key, options.style, engine.PaginationOptions(Event){
                .page = options.page,
                .count = options.count,
                .around = options.around,
                .accessible_name = ui.core.copy(options.label),
                .change = sends(ui, usize, options.onChange),
            });
        }

        pub const StepsOptions = struct {
            key: ?Key = null,
            /// What screen readers call it.
            label: []const u8 = "Progress",
            /// Their names, in order.
            steps: []const []const u8,
            /// The one being done. Those before it are ticked.
            current: usize,
            /// Which way it runs.
            direction: enum { horizontal, vertical } = .horizontal,
            /// With it, steps that are done can be gone back to.
            onChange: ?*const fn (*Root, usize) void = null,
            style: Style = .{},
        };

        /// How far along something with several steps is.
        pub fn steps(ui: *Self, options: StepsOptions) Node {
            return engineOf(ui, "stepper", options.key, options.style, engine.StepperOptions(Event){
                .steps = ui.core.copyAll(options.steps),
                .current = options.current,
                .axis = switch (options.direction) {
                    .horizontal => .horizontal,
                    .vertical => .vertical,
                },
                .accessible_name = ui.core.copy(options.label),
                .change = sends(ui, usize, options.onChange),
            });
        }

        pub const LinkOptions = struct {
            key: ?Key = null,
            /// The words of the link.
            label: []const u8,
            /// Opened in the browser when it is pressed.
            url: []const u8 = "",
            /// Called in the place of opening `url`.
            onClick: ?Click = null,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            style: Style = .{},
        };

        /// Words that lead somewhere.
        pub fn link(ui: *Self, options: LinkOptions) Node {
            return ui.core.widget(ui.keyOf(options.key), options.style, widgets.Link{
                .text = ui.core.copy(options.label),
                .options = .{
                    .url = if (options.url.len > 0) ui.core.copy(options.url) else null,
                    .activate = event(ui, void, options.onClick),
                    .enabled = options.enabled,
                },
            });
        }

        pub const FieldOptions = struct {
            key: ?Key = null,
            /// Stands over the control and names it.
            label: []const u8,
            /// The control it is about: an `input`, a `select`.
            control: Node,
            /// A line under it, while there is no problem.
            help: []const u8 = "",
            /// What is wrong with it, shown in the place of `help`.
            problem: []const u8 = "",
            /// Marks the label.
            required: bool = false,
            style: Style = .{},
        };

        /// A caption above a control, with help or what is wrong below it.
        pub fn field(ui: *Self, options: FieldOptions) Node {
            return ui.core.widget(ui.keyOf(options.key), options.style, widgets.Field{
                .options = .{
                    .label = ui.core.copy(options.label),
                    .help = ui.core.copy(options.help),
                    .problem = ui.core.copy(options.problem),
                    .required = options.required,
                },
                .control = options.control,
            });
        }
    };
}
