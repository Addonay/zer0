//! Intrusive doubly linked lists. Nodes embed their links, so no allocation
//! happens when an element joins or leaves a list.
const std = @import("std");

/// A list over `T` using the `?*T` fields named `next_name` and `prev_name`.
pub fn ListNamed(comptime T: type, comptime next_name: []const u8, comptime prev_name: []const u8) type {
    comptime {
        if (!@hasField(T, next_name) or !@hasField(T, prev_name)) {
            @compileError(@typeName(T) ++ " needs fields '" ++ next_name ++ "' and '" ++ prev_name ++ "'");
        }
        if (@FieldType(T, next_name) != ?*T or @FieldType(T, prev_name) != ?*T) {
            @compileError("intrusive list fields must have type ?*" ++ @typeName(T));
        }
    }
    return struct {
        head: ?*T = null,
        tail: ?*T = null,
        len: usize = 0,

        const Self = @This();

        fn nextField(node: *T) *?*T {
            return &@field(node, next_name);
        }

        fn prevField(node: *T) *?*T {
            return &@field(node, prev_name);
        }

        pub fn isEmpty(self: *const Self) bool {
            return self.len == 0;
        }

        pub fn pushBack(self: *Self, node: *T) void {
            nextField(node).* = null;
            prevField(node).* = self.tail;
            if (self.tail) |tail| nextField(tail).* = node else self.head = node;
            self.tail = node;
            self.len += 1;
        }

        pub fn pushFront(self: *Self, node: *T) void {
            prevField(node).* = null;
            nextField(node).* = self.head;
            if (self.head) |head| prevField(head).* = node else self.tail = node;
            self.head = node;
            self.len += 1;
        }

        pub fn insertBefore(self: *Self, existing: *T, node: *T) void {
            const prev = prevField(existing).*;
            prevField(node).* = prev;
            nextField(node).* = existing;
            prevField(existing).* = node;
            if (prev) |p| nextField(p).* = node else self.head = node;
            self.len += 1;
        }

        pub fn insertAfter(self: *Self, existing: *T, node: *T) void {
            const next = nextField(existing).*;
            nextField(node).* = next;
            prevField(node).* = existing;
            nextField(existing).* = node;
            if (next) |n| prevField(n).* = node else self.tail = node;
            self.len += 1;
        }

        pub fn remove(self: *Self, node: *T) void {
            const prev = prevField(node).*;
            const next = nextField(node).*;
            if (prev) |p| nextField(p).* = next else self.head = next;
            if (next) |n| prevField(n).* = prev else self.tail = prev;
            nextField(node).* = null;
            prevField(node).* = null;
            self.len -= 1;
        }

        pub fn popFront(self: *Self) ?*T {
            const node = self.head orelse return null;
            self.remove(node);
            return node;
        }

        pub fn popBack(self: *Self) ?*T {
            const node = self.tail orelse return null;
            self.remove(node);
            return node;
        }

        pub fn clear(self: *Self) void {
            while (self.popFront()) |_| {}
        }

        pub fn contains(self: *const Self, needle: *T) bool {
            var cursor = self.head;
            while (cursor) |node| : (cursor = nextField(node).*) {
                if (node == needle) return true;
            }
            return false;
        }

        pub const Iterator = struct {
            cursor: ?*T,

            pub fn next(it: *Iterator) ?*T {
                const node = it.cursor orelse return null;
                it.cursor = @field(node, next_name);
                return node;
            }
        };

        pub fn iterator(self: *const Self) Iterator {
            return .{ .cursor = self.head };
        }

        pub const ReverseIterator = struct {
            cursor: ?*T,

            pub fn next(it: *ReverseIterator) ?*T {
                const node = it.cursor orelse return null;
                it.cursor = @field(node, prev_name);
                return node;
            }
        };

        pub fn reverseIterator(self: *const Self) ReverseIterator {
            return .{ .cursor = self.tail };
        }
    };
}

/// Uses fields named `next` and `prev`.
pub fn List(comptime T: type) type {
    return ListNamed(T, "next", "prev");
}

test "intrusive list links and unlinks nodes" {
    const Node = struct {
        value: u32,
        next: ?*@This() = null,
        prev: ?*@This() = null,
    };
    var a = Node{ .value = 1 };
    var b = Node{ .value = 2 };
    var c = Node{ .value = 3 };

    var list = List(Node){};
    list.pushBack(&a);
    list.pushBack(&c);
    list.insertBefore(&c, &b);
    try std.testing.expectEqual(@as(usize, 3), list.len);
    try std.testing.expect(list.head == &a and list.tail == &c);
    try std.testing.expect(b.prev == &a and b.next == &c);
    try std.testing.expect(list.contains(&b));

    var it = list.iterator();
    try std.testing.expectEqual(@as(u32, 1), it.next().?.value);
    try std.testing.expectEqual(@as(u32, 2), it.next().?.value);
    try std.testing.expectEqual(@as(u32, 3), it.next().?.value);
    try std.testing.expect(it.next() == null);

    list.remove(&b);
    try std.testing.expect(a.next == &c and c.prev == &a);
    try std.testing.expect(b.next == null and b.prev == null);
    try std.testing.expectEqual(@as(?u32, 3), if (list.popBack()) |n| n.value else null);
    try std.testing.expectEqual(@as(?u32, 1), if (list.popFront()) |n| n.value else null);
    try std.testing.expect(list.isEmpty());
}

test "intrusive list supports custom field names and reverse order" {
    const Entry = struct {
        id: u8,
        fwd: ?*@This() = null,
        back: ?*@This() = null,
    };
    var one = Entry{ .id = 1 };
    var two = Entry{ .id = 2 };
    var list = ListNamed(Entry, "fwd", "back"){};
    list.pushFront(&one);
    list.pushFront(&two);
    var it = list.reverseIterator();
    try std.testing.expectEqual(@as(u8, 1), it.next().?.id);
    try std.testing.expectEqual(@as(u8, 2), it.next().?.id);
    list.clear();
    try std.testing.expect(list.isEmpty() and one.fwd == null and two.back == null);
}
