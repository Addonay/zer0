//! The parts of `UI` that hold other parts or tell the user something: cards,
//! sheets, popovers, banners.
const std = @import("std");
const engine = @import("../ui/widgets.zig");
const ui_mod = @import("../ui/root.zig");
const floating = @import("../ui/floating.zig");
const key_mod = @import("key.zig");
const node = @import("node.zig");
const lower = @import("lower.zig");
const style_mod = @import("style.zig");
const widgets = @import("widgets.zig");
const Source = @import("source.zig").Source;
const Event = @import("event.zig").Event;
const Style = style_mod.Style;

/// How a message reads: its colour, its mark, and how it is announced.
pub const Tone = enum {
    info,
    success,
    warning,
    danger,

    pub fn as(self: Tone, comptime Engine: type) Engine {
        return switch (self) {
            .danger => .failure,
            inline else => |tone| @field(Engine, @tagName(tone)),
        };
    }
};
/// The colour of a badge.
pub const BadgeTone = enum { neutral, primary, success, warning, danger };
pub const Side = floating.Side;
pub const Alignment = floating.Alignment;

pub fn Surfaces(comptime Self: type, comptime Root: type) type {
    return struct {
        const Node = node.Node;
        // As in `UI`, from `Root`: editors cannot look them up in `Self`.
        const Key = key_mod.KeyOf(Root);
        const Click = *const fn (*Root) void;

        fn click(ui: *Self, handler: ?Click) ?Event {
            return ui.core.eventOf(Root, void, ui.target, handler);
        }

        pub const CardOptions = struct {
            key: ?Key = null,
            /// At the top. Empty leaves it out.
            title: []const u8 = "",
            /// Under the title, quieter.
            subtitle: []const u8 = "",
            /// What screen readers call it, when it has no title.
            label: []const u8 = "",
            /// Makes the whole card a button.
            onClick: ?Click = null,
            /// Drawn as the chosen one.
            selected: bool = false,
            /// What is inside, in order.
            children: []const Node = &.{},
            style: Style = .{},
        };

        /// A raised box for things that belong together.
        pub fn card(ui: *Self, options: CardOptions) Node {
            const core = ui.core;
            return core.widget(ui.keyOf(options.key), options.style, widgets.Card{
                .options = .{
                    .title = core.copy(options.title),
                    .subtitle = core.copy(options.subtitle),
                    .accessible_name = if (options.label.len > 0)
                        core.copy(options.label)
                    else
                        null,
                    .activate = click(ui, options.onClick),
                    .selected = options.selected,
                },
                .children = core.slice(Node, options.children),
            });
        }

        pub const BadgeOptions = struct {
            key: ?Key = null,
            /// The word or number on it.
            label: []const u8,
            /// Which of the theme's colours it has.
            tone: BadgeTone = .neutral,
            style: Style = .{},
        };

        /// A word or number on a small coloured pill.
        pub fn badge(ui: *Self, options: BadgeOptions) Node {
            return ui.core.widget(ui.keyOf(options.key), options.style, widgets.Badge{
                .label = ui.core.copy(options.label),
                .tone = switch (options.tone) {
                    .neutral => .neutral,
                    .primary => .accent,
                    .success => .success,
                    .warning => .warning,
                    .danger => .destructive,
                },
            });
        }

        pub const AvatarOptions = struct {
            key: ?Key = null,
            /// The person or thing. Its initials are shown while there is no
            /// picture, in a colour that stays the same for the name.
            name: []const u8,
            /// The picture. Without one it shows the initials.
            src: ?Source = null,
            /// Pixels, both ways.
            size: f32 = 32,
            style: Style = .{},
        };

        /// A round picture of someone, or their initials.
        pub fn avatar(ui: *Self, options: AvatarOptions) Node {
            const core = ui.core;
            const picture = if (options.src) |src| src.copy(core.arena) catch |err| {
                core.fail(err);
                return .empty;
            } else null;
            const Avatar = widgets.Engine("avatar", engine.AvatarOptions);
            return core.widget(ui.keyOf(options.key), options.style, Avatar{ .options = .{
                .name = core.copy(options.name),
                .size = options.size,
                .picture = if (picture) |src| src.toImage() else null,
            } });
        }

        pub const BannerOptions = struct {
            key: ?Key = null,
            /// Which of the theme's colours it has.
            tone: Tone = .info,
            /// The first line, which stands out.
            title: []const u8,
            /// More about it, under the title.
            text: []const u8 = "",
            /// The words on a button. Empty leaves it out.
            action: []const u8 = "",
            /// Called when the button in it is pressed.
            onAction: ?Click = null,
            /// With one it has a button to close it.
            onDismiss: ?Click = null,
            style: Style = .{},
        };

        /// A message across the top of what it is about.
        pub fn banner(ui: *Self, options: BannerOptions) Node {
            const core = ui.core;
            const Banner = widgets.Engine("banner", engine.BannerOptions(Event));
            return core.widget(ui.keyOf(options.key), options.style, Banner{ .options = .{
                .tone = options.tone.as(engine.Tone),
                .title = core.copy(options.title),
                .body = core.copy(options.text),
                .action_label = core.copy(options.action),
                .action = click(ui, options.onAction),
                .dismiss = click(ui, options.onDismiss),
            } });
        }

        pub const EmptyStateOptions = struct {
            key: ?Key = null,
            /// What is missing.
            title: []const u8,
            /// What to do about it.
            text: []const u8 = "",
            /// A mark above the title.
            icon: ?node.Icon = .info,
            /// The words on a button. Empty leaves it out.
            action: []const u8 = "",
            /// Called when the button is pressed.
            onAction: ?Click = null,
            style: Style = .{},
        };

        /// What to show where there is nothing to show yet.
        pub fn emptyState(ui: *Self, options: EmptyStateOptions) Node {
            const core = ui.core;
            return core.widget(ui.keyOf(options.key), options.style, widgets.EmptyState{
                .options = .{
                    .title = core.copy(options.title),
                    .body = core.copy(options.text),
                    .glyph = options.icon,
                    .action_label = core.copy(options.action),
                    .action = click(ui, options.onAction),
                },
            });
        }

        pub const PopoverOptions = struct {
            key: ?Key = null,
            /// The button it opens from. It needs no `onClick`.
            trigger: Node,
            content: Node,
            /// What screen readers call it.
            label: []const u8 = "",
            /// The side it opens on, when there is room.
            side: Side = .bottom,
            /// The edge of the trigger it lines up with.
            alignment: Alignment = .start,
            /// Pixels between the two.
            gap: u8 = 4,
            /// As wide as the trigger.
            match_width: bool = false,
            /// Of the box that opens.
            style: Style = .{},
        };

        /// A box that opens beside a button. It opens and closes by itself.
        pub fn popover(ui: *Self, options: PopoverOptions) Node {
            return ui.core.widget(ui.keyOf(options.key), options.style, widgets.Popover{
                .trigger = options.trigger,
                .content = options.content,
                .options = .{
                    .side = options.side,
                    .alignment = options.alignment,
                    .gap = options.gap,
                    .match_width = options.match_width,
                    .accessible_name = ui.core.copy(options.label),
                },
            });
        }

        pub const ConfirmOptions = struct {
            key: ?Key = null,
            /// The question.
            title: []const u8,
            /// What happens after a yes.
            text: []const u8 = "",
            /// Say what it does, such as "Delete", not "OK".
            action: []const u8 = "OK",
            /// Empty leaves the button out, for something to read only.
            cancel: []const u8 = "Cancel",
            /// It destroys something.
            danger: bool = false,
            /// Called when the answer is yes.
            onConfirm: Click,
            /// Also Escape.
            onCancel: Click,
            /// Pixels.
            width: f32 = 380,
        };

        /// A question over the window. Show it by putting it in the tree.
        pub fn confirm(ui: *Self, options: ConfirmOptions) Node {
            const core = ui.core;
            const Confirm = widgets.Engine("confirm", engine.ConfirmOptions(Event));
            return core.widget(ui.keyOf(options.key), .{}, Confirm{ .options = .{
                .title = core.copy(options.title),
                .message = core.copy(options.text),
                .confirm_label = core.copy(options.action),
                .cancel_label = core.copy(options.cancel),
                .danger = options.danger,
                .confirm = click(ui, options.onConfirm).?,
                .cancel = click(ui, options.onCancel).?,
                .width = options.width,
            } });
        }

        pub const SheetOptions = struct {
            key: ?Key = null,
            /// What screen readers call it.
            label: []const u8,
            /// The edge of the window it slides in from.
            side: Side = .right,
            /// Pixels from that edge.
            size: f32 = 360,
            /// Nothing behind it can be used while it is open.
            modal: bool = true,
            /// Escape, or a press beside it.
            onDismiss: ?Click = null,
            /// What is inside, in order.
            children: []const Node,
            style: Style = .{},
        };

        /// A panel from the edge of the window. Show it by putting it in the
        /// tree, and leave it out to close it.
        pub fn sheet(ui: *Self, options: SheetOptions) Node {
            const core = ui.core;
            return core.widget(ui.keyOf(options.key), options.style, widgets.Sheet{
                .options = .{
                    .side = options.side,
                    .size = options.size,
                    .modal = options.modal,
                    .accessible_name = core.copy(options.label),
                    .dismiss = click(ui, options.onDismiss),
                },
                .children = core.slice(Node, options.children),
            });
        }

        pub const SplitOptions = struct {
            key: ?Key = null,
            /// What screen readers call the line between.
            label: []const u8 = "Resize",
            /// The pane on the left or at the top.
            first: Node,
            /// The other one.
            second: Node,
            /// Whether the panes are side by side or under each other.
            direction: enum { horizontal, vertical } = .horizontal,
            /// Pixels of the first, until the user moves the line.
            initial: f32 = 240,
            /// How small each can be made.
            min_first: f32 = 80,
            min_second: f32 = 80,
            style: Style = .{},
        };

        /// Two parts with a line between them to drag.
        pub fn split(ui: *Self, options: SplitOptions) Node {
            return ui.core.widget(ui.keyOf(options.key), options.style, widgets.Split{
                .options = .{
                    .axis = switch (options.direction) {
                        .horizontal => .horizontal,
                        .vertical => .vertical,
                    },
                    .initial = options.initial,
                    .min_first = options.min_first,
                    .min_second = options.min_second,
                    .accessible_name = ui.core.copy(options.label),
                },
                .first = options.first,
                .second = options.second,
            });
        }

        pub const ProgressRingOptions = struct {
            key: ?Key = null,
            /// What screen readers call it.
            label: []const u8 = "Progress",
            /// 0 to 1. Null turns while nobody knows how long it takes.
            value: ?f32 = null,
            /// Pixels, both ways.
            size: f32 = 32,
            style: Style = .{},
        };

        /// How much is done, as a ring.
        pub fn progressRing(ui: *Self, options: ProgressRingOptions) Node {
            const Ring = widgets.Engine("progressRing", engine.ProgressRingOptions);
            return ui.core.widget(ui.keyOf(options.key), options.style, Ring{ .options = .{
                .value = options.value,
                .size = options.size,
                .accessible_name = ui.core.copy(options.label),
            } });
        }

        pub const SpinnerOptions = struct {
            key: ?Key = null,
            /// What screen readers say.
            label: []const u8 = "Loading",
            /// Pixels, both ways.
            size: f32 = 20,
            style: Style = .{},
        };

        /// Something is being done.
        pub fn spinner(ui: *Self, options: SpinnerOptions) Node {
            return ui.core.widget(ui.keyOf(options.key), options.style, widgets.Spinner{
                .label = ui.core.copy(options.label),
                .size = options.size,
            });
        }

        pub const IconButtonOptions = struct {
            key: ?Key = null,
            /// The mark on it.
            icon: node.Icon,
            /// What it does: shown when the pointer rests on it, and said by
            /// screen readers.
            label: []const u8,
            /// Called when it is pressed, or chosen with Enter.
            onClick: ?Click = null,
            /// How much it stands out.
            variant: node.Variant = .ghost,
            /// How big it is.
            size: node.ControlSize = .md,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// Whether it is the chosen one.
            selected: bool = false,
            style: Style = .{},
        };

        /// A square button with a mark and no words.
        pub fn iconButton(ui: *Self, options: IconButtonOptions) Node {
            const square: Style = .{};
            return ui.button(.{
                .key = options.key,
                .label = options.label,
                .tip = options.label,
                .content = ui.icon(options.icon),
                .onClick = options.onClick,
                .variant = options.variant,
                .size = options.size,
                .enabled = options.enabled,
                .selected = options.selected,
                .style = square.p(0).aspect(1).center().with(options.style),
            });
        }

        /// A key as it looks on a keyboard. `ui.keyHint("Ctrl")`.
        pub fn keyHint(ui: *Self, name: []const u8) Node {
            const plain: Style = .{};
            return ui.text(.{ .value = name, .style = plain
                .px(1.5).py(0.5)
                .rounded(.sm)
                .bg(.surface)
                .border(.border)
                .text(.xs)
                .fg(.muted) });
        }

        pub const DisclosureOptions = struct {
            key: ?Key = null,
            /// What is pressed to open it.
            title: []const u8,
            /// Open the first time it is shown.
            initially_open: bool = false,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// What it opens to.
            content: Node,
            style: Style = .{},
        };

        /// As `accordion`, but it opens and closes by itself, for when the app
        /// has no use for whether it is open.
        pub fn disclosure(ui: *Self, options: DisclosureOptions) Node {
            const core = ui.core;
            return core.widget(ui.keyOf(options.key), options.style, widgets.Disclosure{
                .options = .{
                    .title = core.copy(options.title),
                    .initially_open = options.initially_open,
                    .enabled = options.enabled,
                },
                .content = options.content,
            });
        }
    };
}
