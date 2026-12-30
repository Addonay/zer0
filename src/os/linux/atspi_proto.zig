//! AT-SPI2 vocabulary for the accessibility bridge (`atspi.zig`): role and
//! state numbers, introspection data and text navigation over UTF-8 with
//! character offsets. Numbers follow at-spi2-core's `atspi-constants.h`.
const std = @import("std");
const types = @import("../types.zig");

/// The subset of `AtspiRole` zer0 produces.
pub const Role = enum(u32) {
    canvas = 6,
    alert = 2,
    check_box = 7,
    check_menu_item = 8,
    column_header = 10,
    combo_box = 11,
    dialog = 16,
    frame = 23,
    image = 27,
    label = 29,
    list = 31,
    list_item = 32,
    menu = 33,
    menu_bar = 34,
    menu_item = 35,
    page_tab = 37,
    page_tab_list = 38,
    panel = 39,
    password_text = 40,
    progress_bar = 42,
    push_button = 43,
    radio_button = 44,
    scroll_pane = 49,
    separator = 50,
    slider = 51,
    spin_button = 52,
    status_bar = 54,
    table = 55,
    table_cell = 56,
    toggle_button = 62,
    tool_bar = 63,
    tree = 65,
    application = 75,
    entry = 79,
    heading = 83,
    link = 88,
    table_row = 90,
    tree_item = 91,
    list_box = 98,
    landmark = 110,
    static = 116,

    /// The name `atspi_role_get_name` gives.
    pub fn name(r: Role) []const u8 {
        return switch (r) {
            .check_box => "check box",
            .combo_box => "combo box",
            .list_item => "list item",
            .page_tab => "page tab",
            .page_tab_list => "page tab list",
            .password_text => "password text",
            .progress_bar => "progress bar",
            .push_button => "push button",
            .radio_button => "radio button",
            .scroll_pane => "scroll pane",
            .toggle_button => "toggle button",
            .list_box => "list box",
            .check_menu_item => "check menu item",
            .column_header => "column header",
            .menu_bar => "menu bar",
            .menu_item => "menu item",
            .spin_button => "spin button",
            .status_bar => "status bar",
            .table_cell => "table cell",
            .tool_bar => "tool bar",
            .table_row => "table row",
            .tree_item => "tree item",
            inline else => |t| @tagName(t),
        };
    }
};

pub fn roleOf(n: *const types.AccessNode) Role {
    return switch (n.role) {
        .unknown, .group => .panel,
        .region => .landmark,
        .heading => .heading,
        .label => .label,
        .button => .push_button,
        .toggle_button => .toggle_button,
        .checkbox => .check_box,
        .radio => .radio_button,
        .text_input => if (n.states.protected) .password_text else .entry,
        .combobox => .combo_box,
        .listbox => .list_box,
        .option => .list_item,
        .dialog => .dialog,
        .tab => .page_tab,
        .tab_list => .page_tab_list,
        .image => .image,
        .canvas => .canvas,
        .scroll_area => .scroll_pane,
        .slider => .slider,
        .progressbar => .progress_bar,
        .separator => .separator,
        .badge => .static,
        .menu => .menu,
        .menu_bar => .menu_bar,
        .menu_item => .menu_item,
        .menu_item_check => .check_menu_item,
        .alert => .alert,
        .status => .status_bar,
        .link => .link,
        .table => .table,
        .table_row => .table_row,
        .table_cell => .table_cell,
        .column_header => .column_header,
        .tree => .tree,
        .tree_item => .tree_item,
        .spin_button => .spin_button,
        .toolbar => .tool_bar,
        .list => .list,
        .list_item => .list_item,
    };
}

/// `AtspiStateType` bit numbers.
pub const State = enum(u6) {
    active = 1,
    busy = 3,
    checked = 4,
    collapsed = 5,
    editable = 7,
    enabled = 8,
    expandable = 9,
    expanded = 10,
    focusable = 11,
    focused = 12,
    horizontal = 14,
    modal = 16,
    multi_line = 17,
    pressed = 20,
    resizable = 21,
    selectable = 22,
    selected = 23,
    sensitive = 24,
    showing = 25,
    single_line = 26,
    visible = 30,
    indeterminate = 32,
    selectable_text = 38,
    checkable = 41,
    read_only = 43,
};

/// A 64-bit AT-SPI state set, sent as `au` (low word first).
pub const StateSet = struct {
    bits: u64 = 0,

    pub fn set(s: *StateSet, st: State, on: bool) void {
        const m = @as(u64, 1) << @backingInt(st);
        if (on) s.bits |= m else s.bits &= ~m;
    }

    pub fn has(s: StateSet, st: State) bool {
        return s.bits & (@as(u64, 1) << @backingInt(st)) != 0;
    }

    pub fn words(s: StateSet) [2]u32 {
        return .{ @truncate(s.bits), @truncate(s.bits >> 32) };
    }
};

pub fn statesOf(n: *const types.AccessNode) StateSet {
    const f = n.states;
    var s: StateSet = .{};
    s.set(.enabled, !f.disabled);
    s.set(.sensitive, !f.disabled);
    s.set(.showing, true);
    s.set(.visible, true);
    s.set(.focusable, f.focusable);
    s.set(.focused, f.focused);
    s.set(.busy, f.busy);
    s.set(.modal, f.modal);
    s.set(.indeterminate, f.indeterminate);
    s.set(.checked, f.checked);
    s.set(.selected, f.selected);
    switch (n.role) {
        .checkbox, .radio, .toggle_button => s.set(.checkable, true),
        else => {},
    }
    switch (n.role) {
        .option, .tab, .radio, .table_row, .tree_item, .list_item => s.set(.selectable, true),
        else => {},
    }
    if (n.role == .toggle_button) s.set(.pressed, f.checked);
    if (f.expandable or f.expanded) {
        s.set(.expandable, true);
        s.set(.expanded, f.expanded);
        s.set(.collapsed, !f.expanded);
    }
    if (n.role == .text_input) {
        s.set(.multi_line, f.multi_line);
        s.set(.single_line, !f.multi_line);
        s.set(.editable, f.editable and !f.disabled);
        s.set(.read_only, !f.editable);
        s.set(.selectable_text, true);
    }
    if (n.role == .slider or n.role == .progressbar) s.set(.horizontal, true);
    return s;
}

/// State changes reported as `object:state-changed:<name>` events, with the
/// AT-SPI state they announce.
pub const tracked_states = [_]State{ .focused, .checked, .selected, .expanded, .enabled, .sensitive, .busy, .indeterminate, .pressed };

pub fn stateName(st: State) []const u8 {
    return switch (st) {
        .selectable_text => "selectable-text",
        .single_line => "single-line",
        .multi_line => "multi-line",
        .read_only => "read-only",
        inline else => |t| @tagName(t),
    };
}

/// The default action's name: "click" for controls Orca presses, as GTK
/// names them.
pub fn actionName(n: *const types.AccessNode) []const u8 {
    return switch (n.role) {
        .button, .toggle_button, .checkbox, .radio, .tab, .option => "click",
        else => "activate",
    };
}

// ---- introspection ---------------------------------------------------------

pub const Interface = enum {
    accessible,
    application,
    component,
    action,
    value,
    text,
    editable_text,
    selection,
    table,
    table_cell,
    collection,

    pub fn dbusName(i: Interface) []const u8 {
        return switch (i) {
            .editable_text => "org.a11y.atspi.EditableText",
            .table_cell => "org.a11y.atspi.TableCell",
            inline else => |t| "org.a11y.atspi." ++ comptime capitalized(@tagName(t)),
        };
    }

    pub fn fromName(name: []const u8) ?Interface {
        inline for (comptime std.enums.values(Interface)) |i| {
            if (std.mem.eql(u8, name, i.dbusName())) return i;
        }
        return null;
    }

    pub fn xml(i: Interface) []const u8 {
        return switch (i) {
            .accessible => accessible_xml,
            .application => application_xml,
            .component => component_xml,
            .action => action_xml,
            .value => value_xml,
            .text => text_xml,
            .editable_text => editable_text_xml,
            .selection => selection_xml,
            .table => table_xml,
            .table_cell => table_cell_xml,
            .collection => collection_xml,
        };
    }
};

/// Roles whose children can be selected through the Selection interface.
pub fn isSelectionContainer(role: types.AccessRole) bool {
    return switch (role) {
        .listbox, .tab_list, .tree, .table, .list, .menu, .menu_bar => true,
        else => false,
    };
}

pub fn isSelectable(role: types.AccessRole) bool {
    return switch (role) {
        .option, .tab, .tree_item, .table_row, .list_item, .menu_item, .menu_item_check => true,
        else => false,
    };
}

/// `AtspiRelationType` values zer0 reports.
pub const Relation = enum(u32) {
    label_for = 1,
    labelled_by = 2,
    description_for = 17,
    described_by = 18,
};

/// `AtspiCollectionMatchType`.
pub const MatchType = enum(i32) { invalid = 0, all = 1, any = 2, none = 3, empty = 4, _ };
/// `AtspiCollectionSortOrder`.
pub const SortOrder = enum(u32) { invalid = 0, canonical = 1, flow = 2, tab = 3, reverse_canonical = 4, reverse_flow = 5, reverse_tab = 6, _ };
/// `AtspiCollectionTreeTraversalType`.
pub const TreeTraversal = enum(u32) { restrict_children = 0, restrict_sibling = 1, inorder = 2, _ };

pub fn isReverse(order: SortOrder) bool {
    return order == .reverse_canonical or order == .reverse_flow or order == .reverse_tab;
}

fn capitalized(comptime s: []const u8) []const u8 {
    comptime {
        var out: [s.len]u8 = s[0..s.len].*;
        out[0] = std.ascii.toUpper(out[0]);
        const final = out;
        return &final;
    }
}

pub const Interfaces = std.EnumSet(Interface);

pub const xml_header =
    \\<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
    \\<node>
    \\<interface name="org.freedesktop.DBus.Introspectable"><method name="Introspect"><arg type="s" direction="out"/></method></interface>
    \\<interface name="org.freedesktop.DBus.Properties"><method name="Get"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="out"/></method><method name="GetAll"><arg type="s" direction="in"/><arg type="a{sv}" direction="out"/></method><method name="Set"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="in"/></method></interface>
    \\
;
pub const xml_footer = "</node>\n";

pub const cache_xml =
    \\<interface name="org.a11y.atspi.Cache"><method name="GetItems"><arg type="a((so)(so)(so)iiassusau)" direction="out"/></method><signal name="AddAccessible"><arg type="((so)(so)(so)iiassusau)"/></signal><signal name="RemoveAccessible"><arg type="(so)"/></signal></interface>
    \\
;
const accessible_xml =
    \\<interface name="org.a11y.atspi.Accessible"><property name="Name" type="s" access="read"/><property name="Description" type="s" access="read"/><property name="Parent" type="(so)" access="read"/><property name="ChildCount" type="i" access="read"/><property name="Locale" type="s" access="read"/><property name="AccessibleId" type="s" access="read"/><property name="HelpText" type="s" access="read"/>
    \\<method name="GetChildAtIndex"><arg type="i" direction="in"/><arg type="(so)" direction="out"/></method><method name="GetChildren"><arg type="a(so)" direction="out"/></method><method name="GetIndexInParent"><arg type="i" direction="out"/></method><method name="GetRelationSet"><arg type="a(ua(so))" direction="out"/></method><method name="GetRole"><arg type="u" direction="out"/></method><method name="GetRoleName"><arg type="s" direction="out"/></method><method name="GetLocalizedRoleName"><arg type="s" direction="out"/></method><method name="GetState"><arg type="au" direction="out"/></method><method name="GetAttributes"><arg type="a{ss}" direction="out"/></method><method name="GetApplication"><arg type="(so)" direction="out"/></method><method name="GetInterfaces"><arg type="as" direction="out"/></method></interface>
    \\
;
const application_xml =
    \\<interface name="org.a11y.atspi.Application"><property name="ToolkitName" type="s" access="read"/><property name="Version" type="s" access="read"/><property name="AtspiVersion" type="s" access="read"/><property name="Id" type="i" access="readwrite"/><method name="GetLocale"><arg type="u" direction="in"/><arg type="s" direction="out"/></method><method name="RegisterEventListener"><arg type="s" direction="in"/></method><method name="DeregisterEventListener"><arg type="s" direction="in"/></method></interface>
    \\
;
const component_xml =
    \\<interface name="org.a11y.atspi.Component"><method name="Contains"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="u" direction="in"/><arg type="b" direction="out"/></method><method name="GetAccessibleAtPoint"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="u" direction="in"/><arg type="(so)" direction="out"/></method><method name="GetExtents"><arg type="u" direction="in"/><arg type="(iiii)" direction="out"/></method><method name="GetPosition"><arg type="u" direction="in"/><arg type="i" direction="out"/><arg type="i" direction="out"/></method><method name="GetSize"><arg type="i" direction="out"/><arg type="i" direction="out"/></method><method name="GetLayer"><arg type="u" direction="out"/></method><method name="GetMDIZOrder"><arg type="n" direction="out"/></method><method name="GrabFocus"><arg type="b" direction="out"/></method><method name="GetAlpha"><arg type="d" direction="out"/></method><method name="ScrollTo"><arg type="u" direction="in"/><arg type="b" direction="out"/></method><method name="ScrollToPoint"><arg type="u" direction="in"/><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="b" direction="out"/></method></interface>
    \\
;
const action_xml =
    \\<interface name="org.a11y.atspi.Action"><property name="NActions" type="i" access="read"/><method name="GetNActions"><arg type="i" direction="out"/></method><method name="GetName"><arg type="i" direction="in"/><arg type="s" direction="out"/></method><method name="GetLocalizedName"><arg type="i" direction="in"/><arg type="s" direction="out"/></method><method name="GetDescription"><arg type="i" direction="in"/><arg type="s" direction="out"/></method><method name="GetKeyBinding"><arg type="i" direction="in"/><arg type="s" direction="out"/></method><method name="GetActions"><arg type="a(sss)" direction="out"/></method><method name="DoAction"><arg type="i" direction="in"/><arg type="b" direction="out"/></method></interface>
    \\
;
const value_xml =
    \\<interface name="org.a11y.atspi.Value"><property name="MinimumValue" type="d" access="read"/><property name="MaximumValue" type="d" access="read"/><property name="MinimumIncrement" type="d" access="read"/><property name="CurrentValue" type="d" access="readwrite"/><property name="Text" type="s" access="read"/></interface>
    \\
;
const editable_text_xml =
    \\<interface name="org.a11y.atspi.EditableText"><method name="SetTextContents"><arg type="s" direction="in"/><arg type="b" direction="out"/></method><method name="InsertText"><arg type="i" direction="in"/><arg type="s" direction="in"/><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="CopyText"><arg type="i" direction="in"/><arg type="i" direction="in"/></method><method name="CutText"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="DeleteText"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="PasteText"><arg type="i" direction="in"/><arg type="b" direction="out"/></method></interface>
    \\
;
const selection_xml =
    \\<interface name="org.a11y.atspi.Selection"><property name="NSelectedChildren" type="i" access="read"/><method name="GetSelectedChild"><arg type="i" direction="in"/><arg type="(so)" direction="out"/></method><method name="SelectChild"><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="DeselectSelectedChild"><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="IsChildSelected"><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="SelectAll"><arg type="b" direction="out"/></method><method name="ClearSelection"><arg type="b" direction="out"/></method><method name="DeselectChild"><arg type="i" direction="in"/><arg type="b" direction="out"/></method></interface>
    \\
;
const table_xml =
    \\<interface name="org.a11y.atspi.Table"><property name="NRows" type="i" access="read"/><property name="NColumns" type="i" access="read"/><property name="Caption" type="(so)" access="read"/><property name="Summary" type="(so)" access="read"/><property name="NSelectedRows" type="i" access="read"/><property name="NSelectedColumns" type="i" access="read"/>
    \\<method name="GetAccessibleAt"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="(so)" direction="out"/></method><method name="GetIndexAt"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="i" direction="out"/></method><method name="GetRowAtIndex"><arg type="i" direction="in"/><arg type="i" direction="out"/></method><method name="GetColumnAtIndex"><arg type="i" direction="in"/><arg type="i" direction="out"/></method><method name="GetRowDescription"><arg type="i" direction="in"/><arg type="s" direction="out"/></method><method name="GetColumnDescription"><arg type="i" direction="in"/><arg type="s" direction="out"/></method><method name="GetRowExtentAt"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="i" direction="out"/></method><method name="GetColumnExtentAt"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="i" direction="out"/></method><method name="GetRowHeader"><arg type="i" direction="in"/><arg type="(so)" direction="out"/></method><method name="GetColumnHeader"><arg type="i" direction="in"/><arg type="(so)" direction="out"/></method><method name="GetSelectedRows"><arg type="ai" direction="out"/></method><method name="GetSelectedColumns"><arg type="ai" direction="out"/></method><method name="IsRowSelected"><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="IsColumnSelected"><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="IsSelected"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="AddRowSelection"><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="AddColumnSelection"><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="RemoveRowSelection"><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="RemoveColumnSelection"><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="GetRowColumnExtentsAtIndex"><arg type="i" direction="in"/><arg type="b" direction="out"/><arg type="i" direction="out"/><arg type="i" direction="out"/><arg type="i" direction="out"/><arg type="i" direction="out"/><arg type="b" direction="out"/></method></interface>
    \\
;
const table_cell_xml =
    \\<interface name="org.a11y.atspi.TableCell"><property name="ColumnSpan" type="i" access="read"/><property name="Position" type="(ii)" access="read"/><property name="RowSpan" type="i" access="read"/><property name="Table" type="(so)" access="read"/><method name="GetRowHeaderCells"><arg type="a(so)" direction="out"/></method><method name="GetColumnHeaderCells"><arg type="a(so)" direction="out"/></method><method name="GetRowColumnSpan"><arg type="i" direction="out"/><arg type="i" direction="out"/><arg type="i" direction="out"/><arg type="i" direction="out"/></method></interface>
    \\
;
const collection_xml =
    \\<interface name="org.a11y.atspi.Collection"><method name="GetMatches"><arg type="(aiia{ss}iaiiasib)" direction="in"/><arg type="u" direction="in"/><arg type="i" direction="in"/><arg type="b" direction="in"/><arg type="a(so)" direction="out"/></method><method name="GetMatchesTo"><arg type="o" direction="in"/><arg type="(aiia{ss}iaiiasib)" direction="in"/><arg type="u" direction="in"/><arg type="u" direction="in"/><arg type="b" direction="in"/><arg type="i" direction="in"/><arg type="b" direction="in"/><arg type="a(so)" direction="out"/></method><method name="GetMatchesFrom"><arg type="o" direction="in"/><arg type="(aiia{ss}iaiiasib)" direction="in"/><arg type="u" direction="in"/><arg type="u" direction="in"/><arg type="i" direction="in"/><arg type="b" direction="in"/><arg type="a(so)" direction="out"/></method><method name="GetActiveDescendant"><arg type="(so)" direction="out"/></method></interface>
    \\
;
const text_xml =
    \\<interface name="org.a11y.atspi.Text"><property name="CharacterCount" type="i" access="read"/><property name="CaretOffset" type="i" access="read"/><method name="GetText"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="s" direction="out"/></method><method name="GetCaretOffset"><arg type="i" direction="out"/></method><method name="SetCaretOffset"><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="GetCharacterAtOffset"><arg type="i" direction="in"/><arg type="i" direction="out"/></method><method name="GetStringAtOffset"><arg type="i" direction="in"/><arg type="u" direction="in"/><arg type="s" direction="out"/><arg type="i" direction="out"/><arg type="i" direction="out"/></method><method name="GetTextAtOffset"><arg type="i" direction="in"/><arg type="u" direction="in"/><arg type="s" direction="out"/><arg type="i" direction="out"/><arg type="i" direction="out"/></method><method name="GetNSelections"><arg type="i" direction="out"/></method><method name="SetSelection"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="AddSelection"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="RemoveSelection"><arg type="i" direction="in"/><arg type="b" direction="out"/></method><method name="GetSelection"><arg type="i" direction="in"/><arg type="i" direction="out"/><arg type="i" direction="out"/></method><method name="GetCharacterExtents"><arg type="i" direction="in"/><arg type="u" direction="in"/><arg type="i" direction="out"/><arg type="i" direction="out"/><arg type="i" direction="out"/><arg type="i" direction="out"/></method><method name="GetRangeExtents"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="u" direction="in"/><arg type="i" direction="out"/><arg type="i" direction="out"/><arg type="i" direction="out"/><arg type="i" direction="out"/></method><method name="GetOffsetAtPoint"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="u" direction="in"/><arg type="i" direction="out"/></method><method name="GetAttributes"><arg type="i" direction="in"/><arg type="a{ss}" direction="out"/><arg type="i" direction="out"/><arg type="i" direction="out"/></method><method name="GetAttributeRun"><arg type="i" direction="in"/><arg type="b" direction="in"/><arg type="a{ss}" direction="out"/><arg type="i" direction="out"/><arg type="i" direction="out"/></method><method name="GetDefaultAttributes"><arg type="a{ss}" direction="out"/></method><method name="GetDefaultAttributeSet"><arg type="a{ss}" direction="out"/></method></interface>
    \\
;

// ---- text ------------------------------------------------------------------

/// Characters (code points) in `s`; invalid UTF-8 counts bytes.
pub fn charCount(s: []const u8) u32 {
    return @intCast(std.unicode.utf8CountCodepoints(s) catch s.len);
}

/// Byte offset of character `char_off`, clamped to the end.
pub fn byteOffset(s: []const u8, char_off: u32) usize {
    var i: usize = 0;
    var n: u32 = 0;
    while (i < s.len and n < char_off) : (n += 1) i += seqLen(s[i]);
    return @min(i, s.len);
}

/// Character offset of byte `byte_off` (rounded down to a character start).
pub fn charOffset(s: []const u8, byte_off: usize) u32 {
    var i: usize = 0;
    var n: u32 = 0;
    while (i < s.len) : (n += 1) {
        const next = i + seqLen(s[i]);
        if (next > byte_off) break;
        i = next;
    }
    return n;
}

fn seqLen(b: u8) usize {
    return std.unicode.utf8ByteSequenceLength(b) catch 1;
}

/// Characters `[start, end)` of `s`; a negative `end` means the end.
pub fn slice(s: []const u8, start: i32, end: i32) []const u8 {
    const a = byteOffset(s, @intCast(@max(0, start)));
    const b = if (end < 0) s.len else byteOffset(s, @intCast(@max(0, end)));
    return s[a..@max(a, b)];
}

/// The code point at a character offset, or 0 past the end.
pub fn charAt(s: []const u8, char_off: i32) u21 {
    if (char_off < 0) return 0;
    const i = byteOffset(s, @intCast(char_off));
    if (i >= s.len) return 0;
    const len = seqLen(s[i]);
    if (i + len > s.len) return s[i];
    return std.unicode.utf8Decode(s[i..][0..len]) catch s[i];
}

/// `AtspiTextGranularity`.
pub const Granularity = enum(u32) { char = 0, word = 1, sentence = 2, line = 3, paragraph = 4, _ };

/// Map a legacy `AtspiTextBoundaryType` (GetTextAtOffset) to a granularity.
pub fn granularityOfBoundary(b: u32) Granularity {
    return switch (b) {
        0 => .char,
        1, 2 => .word,
        3, 4 => .sentence,
        else => .line,
    };
}

pub const Range = struct { start: u32, end: u32 };

/// The character range of the unit at `offset`. Words are runs of letters
/// and digits (or a run of other characters when `offset` falls between
/// words); lines and paragraphs end after `\n`; sentences end after `.`, `!`
/// or `?` and the spaces that follow.
pub fn unitAt(s: []const u8, offset: i32, g: Granularity) Range {
    const count = charCount(s);
    if (count == 0) return .{ .start = 0, .end = 0 };
    const o: u32 = @min(@as(u32, @intCast(@max(0, offset))), count);
    switch (g) {
        .char => return if (o >= count) .{ .start = count, .end = count } else .{ .start = o, .end = o + 1 },
        .word => {
            const at = if (o < count) o else count - 1;
            const kind = isWordChar(charAt(s, @intCast(at)));
            var a = at;
            while (a > 0 and isWordChar(charAt(s, @intCast(a - 1))) == kind) a -= 1;
            var b = at + 1;
            while (b < count and isWordChar(charAt(s, @intCast(b))) == kind) b += 1;
            return .{ .start = a, .end = b };
        },
        .sentence => {
            var a: u32 = 0;
            var i: u32 = 0;
            while (i < count) {
                var end = i;
                while (end < count and !isSentenceEnd(charAt(s, @intCast(end)))) end += 1;
                if (end < count) end += 1;
                while (end < count and charAt(s, @intCast(end)) == ' ') end += 1;
                if (o < end or end >= count) return .{ .start = a, .end = end };
                a = end;
                i = end;
            }
            return .{ .start = a, .end = count };
        },
        .line, .paragraph, _ => {
            var a: u32 = 0;
            var i: u32 = 0;
            while (i < count) : (i += 1) {
                if (charAt(s, @intCast(i)) == '\n') {
                    if (o <= i) return .{ .start = a, .end = i + 1 };
                    a = i + 1;
                }
            }
            return .{ .start = a, .end = count };
        },
    }
}

fn isWordChar(c: u21) bool {
    if (c < 128) return std.ascii.isAlphanumeric(@intCast(c)) or c == '_' or c == '\'';
    return true;
}

fn isSentenceEnd(c: u21) bool {
    return c == '.' or c == '!' or c == '?' or c == '\n';
}

/// The smallest edit that turns `old` into `new`, in characters: `removed`
/// characters at `start` are replaced by `inserted` characters.
pub const Edit = struct { start: u32, removed: u32, inserted: u32 };

pub fn textEdit(old: []const u8, new: []const u8) ?Edit {
    if (std.mem.eql(u8, old, new)) return null;
    var p: usize = 0;
    while (p < old.len and p < new.len and old[p] == new[p]) p += 1;
    while (p > 0 and p < old.len and old[p] & 0xc0 == 0x80) p -= 1;
    var q: usize = 0;
    while (q < old.len - p and q < new.len - p and old[old.len - 1 - q] == new[new.len - 1 - q]) q += 1;
    while (q > 0 and old.len - q < old.len and old[old.len - q] & 0xc0 == 0x80) q -= 1;
    return .{
        .start = charOffset(old, p),
        .removed = charCount(old[p .. old.len - q]),
        .inserted = charCount(new[p .. new.len - q]),
    };
}

// ---- tests -----------------------------------------------------------------

const testing = std.testing;

test "roles and role names follow at-spi2-core" {
    var n: types.AccessNode = .{ .id = 1, .role = .button };
    try testing.expectEqual(@as(u32, 43), @backingInt(roleOf(&n)));
    try testing.expectEqualStrings("push button", roleOf(&n).name());
    n.role = .text_input;
    try testing.expectEqual(Role.entry, roleOf(&n));
    n.states.protected = true;
    try testing.expectEqual(@as(u32, 40), @backingInt(roleOf(&n)));
    n.role = .slider;
    try testing.expectEqualStrings("slider", roleOf(&n).name());
    try testing.expectEqualStrings("application", Role.application.name());
    try testing.expectEqualStrings("org.a11y.atspi.Component", Interface.component.dbusName());
    try testing.expectEqual(Interface.text, Interface.fromName("org.a11y.atspi.Text").?);
}

test "state sets map flags to AT-SPI bits" {
    var n: types.AccessNode = .{ .id = 1, .role = .checkbox, .states = .{ .focusable = true, .focused = true, .checked = true } };
    const s = statesOf(&n);
    for ([_]State{ .enabled, .sensitive, .showing, .visible, .focusable, .focused, .checked, .checkable }) |st| try testing.expect(s.has(st));
    try testing.expect(!s.has(.selectable));
    // ENABLED(8) | SENSITIVE(24) and friends land in the low word, CHECKABLE(41) in the high word.
    const w = s.words();
    try testing.expect(w[0] & (1 << 8) != 0 and w[0] & (1 << 24) != 0 and w[0] & (1 << 4) != 0);
    try testing.expectEqual(@as(u32, 1 << (41 - 32)), w[1]);
    n = .{ .id = 2, .role = .text_input, .states = .{ .editable = true, .disabled = true } };
    const t = statesOf(&n);
    try testing.expect(!t.has(.enabled) and !t.has(.editable) and t.has(.single_line));
    n = .{ .id = 3, .role = .combobox, .states = .{ .expandable = true } };
    try testing.expect(statesOf(&n).has(.collapsed) and !statesOf(&n).has(.expanded));
    try testing.expectEqualStrings("read-only", stateName(.read_only));
}

test "character offsets over UTF-8" {
    const s = "añb€c";
    try testing.expectEqual(@as(u32, 5), charCount(s));
    try testing.expectEqual(@as(usize, 3), byteOffset(s, 2));
    try testing.expectEqual(@as(u32, 2), charOffset(s, 3));
    try testing.expectEqual(@as(u32, 3), charOffset(s, 5)); // inside '€' rounds down
    try testing.expectEqualStrings("b€", slice(s, 2, 4));
    try testing.expectEqualStrings("€c", slice(s, 3, -1));
    try testing.expectEqual(@as(u21, '€'), charAt(s, 3));
    try testing.expectEqual(@as(u21, 0), charAt(s, 9));
}

test "word, line and sentence units" {
    const s = "Hello wide world.\nNext line! Go";
    try testing.expectEqual(Range{ .start = 6, .end = 10 }, unitAt(s, 7, .word));
    try testing.expectEqual(Range{ .start = 5, .end = 6 }, unitAt(s, 5, .word));
    try testing.expectEqual(Range{ .start = 0, .end = 18 }, unitAt(s, 3, .line));
    try testing.expectEqual(Range{ .start = 18, .end = 31 }, unitAt(s, 20, .line));
    try testing.expectEqual(Range{ .start = 18, .end = 29 }, unitAt(s, 20, .sentence));
    try testing.expectEqual(Range{ .start = 29, .end = 31 }, unitAt(s, 30, .sentence));
    try testing.expectEqual(Range{ .start = 4, .end = 5 }, unitAt(s, 4, .char));
    try testing.expectEqual(Range{ .start = 0, .end = 0 }, unitAt("", 0, .word));
    try testing.expectEqual(Granularity.line, granularityOfBoundary(5));
}

test "text edits are minimal and in characters" {
    try testing.expectEqual(Edit{ .start = 2, .removed = 0, .inserted = 1 }, textEdit("ab", "abc").?);
    try testing.expectEqual(Edit{ .start = 1, .removed = 1, .inserted = 0 }, textEdit("a€b", "ab").?);
    try testing.expectEqual(Edit{ .start = 1, .removed = 1, .inserted = 1 }, textEdit("a€b", "a£b").?);
    try testing.expect(textEdit("same", "same") == null);
}
