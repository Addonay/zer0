//! zer0 reactive engine and state management: push-and-check incremental graph,
//! signals, combinators, scoped ownership, context DI, lenses, transactions
//! with savepoints & validators, reactive collections, undo/redo history, FSMs,
//! turn scheduler, event bus, forms, selection, async resources & query cache,
//! normalized entity tables, versioned persistence, time-travel logs, and a
//! differential reference oracle.
pub const ids = @import("ids.zig");
pub const errors = @import("errors.zig");
pub const phase = @import("phase.zig");
pub const equality = @import("equality.zig");
pub const stats = @import("stats.zig");
pub const edges = @import("edges.zig");
pub const value_store = @import("value_store.zig");
pub const graph = @import("graph.zig");
pub const reads = @import("reads.zig");
pub const cell = @import("cell.zig");
pub const memo = @import("memo.zig");
pub const tx = @import("tx.zig");
pub const batch = @import("batch.zig");
pub const scope = @import("scope.zig");
pub const effect = @import("effect.zig");
pub const binding = @import("binding.zig");
pub const action = @import("action.zig");
pub const list_signal = @import("list_signal.zig");
pub const resource = @import("resource.zig");
pub const snapshot = @import("snapshot.zig");
pub const task = @import("task.zig");
pub const form = @import("form.zig");
pub const history = @import("history.zig");
/// Combinators over cells and memos: map, combine, select, distinct, fold.
pub const signal_ops = @import("signal_ops.zig");
/// Keyed collections whose per-key watchers wake only for their key.
pub const map_signal = @import("map_signal.zig");
/// Normalised tables of records with per-record cells and secondary indexes.
pub const entity_store = @import("entity_store.zig");
/// Field lenses and `StructStore`, a struct with one cell per field.
pub const lens = @import("lens.zig");
/// Single, multiple and range selection over ordered ids.
pub const selection = @import("selection.zig");
/// Optimistic edits that a late error from an older operation cannot undo.
pub const optimistic = @import("optimistic.zig");
/// Snapshots of stores the app does not own, with stamps and retries.
pub const store = @import("store.zig");
/// A keyed cache of fetched data: stale-while-revalidate, tags, budgets.
pub const query_cache = @import("query_cache.zig");
/// Memos per key that go away when their key leaves the set.
pub const computed_map = @import("computed_map.zig");
/// A list mapped from a `ListCell` that remaps only the edited range.
pub const derived_slice = @import("derived_slice.zig");

pub const Graph = graph.Graph;
pub const Reads = reads.Reads;
pub const Cell = cell.Cell;
pub const Read = cell.Read;
pub const Memo = memo.Memo;
pub const Tx = tx.Tx;
pub const Scope = scope.Scope;
pub const ScopeTree = scope.ScopeTree;
pub const Effect = effect.Effect;
pub const Input = binding.Input;
pub const Target = binding.Target;
pub const ActionQueue = action.ActionQueue;
pub const ActionMapper = action.ActionMapper;
pub const ListCell = list_signal.ListCell;
pub const Load = resource.Load;
pub const ResourceController = resource.ResourceController;
pub const SerialQueue = resource.SerialQueue;
pub const JoinCoordinator = resource.JoinCoordinator;
pub const BoundedPool = resource.BoundedPool;
pub const Task = task.Task;
pub const Form = form.Form;
pub const History = history.History;
pub const MapCell = map_signal.MapCell;
pub const SetCell = map_signal.SetCell;
pub const EntityTable = entity_store.EntityTable;
pub const StructStore = lens.StructStore;
pub const SelectionState = selection.SelectionState;
pub const OptimisticState = optimistic.OptimisticState;
pub const ExternalStore = store.ExternalStore;
pub const QueryCache = query_cache.QueryCache;
pub const TaskId = task.TaskId;
pub const Key = ids.Key;
pub const Error = errors.Error;
pub const Phase = phase.Phase;

test {
    @import("std").testing.refAllDecls(@This());
    _ = @import("oracle.zig");
    _ = @import("test_suite.zig");
}
