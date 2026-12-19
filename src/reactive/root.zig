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
pub const journal = @import("journal.zig");
pub const scope = @import("scope.zig");
pub const effect = @import("effect.zig");
pub const binding = @import("binding.zig");
pub const store = @import("store.zig");
pub const action = @import("action.zig");
pub const window_view = @import("window_view.zig");
pub const list_signal = @import("list_signal.zig");
pub const derived_slice = @import("derived_slice.zig");
pub const computed_map = @import("computed_map.zig");
pub const map_signal = @import("map_signal.zig");
pub const signal_ops = @import("signal_ops.zig");
pub const context = @import("context.zig");
pub const lens = @import("lens.zig");
pub const history = @import("history.zig");
pub const fsm = @import("fsm.zig");
pub const scheduler = @import("scheduler.zig");
pub const event_bus = @import("event_bus.zig");
pub const form = @import("form.zig");
pub const selection = @import("selection.zig");
pub const resource = @import("resource.zig");
pub const delivery = @import("delivery.zig");
pub const query_cache = @import("query_cache.zig");
pub const entity_store = @import("entity_store.zig");
pub const persist = @import("persist.zig");
pub const optimistic = @import("optimistic.zig");
pub const snapshot = @import("snapshot.zig");
pub const time_travel = @import("time_travel.zig");
pub const oracle = @import("oracle.zig");
pub const test_suite = @import("test_suite.zig");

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
pub const ExternalProducer = store.ExternalProducer;
pub const ExternalStore = store.ExternalStore;
pub const ActionQueue = action.ActionQueue;
pub const ActionMapper = action.ActionMapper;
pub const WindowView = window_view.WindowView;
pub const ListCell = list_signal.ListCell;
pub const DerivedList = derived_slice.DerivedList;
pub const ComputedMap = computed_map.ComputedMap;
pub const MapCell = map_signal.MapCell;
pub const SetCell = map_signal.SetCell;
pub const ContextStore = context.ContextStore;
pub const Lens = lens.Lens;
pub const StructStore = lens.StructStore;
pub const History = history.History;
pub const Machine = fsm.Machine;
pub const TurnScheduler = scheduler.TurnScheduler;
pub const Topic = event_bus.Topic;
pub const FieldState = form.FieldState;
pub const FormController = form.FormController;
pub const SelectionState = selection.SelectionState;
pub const Load = resource.Load;
pub const ResourceController = resource.ResourceController;
pub const SerialQueue = resource.SerialQueue;
pub const JoinCoordinator = resource.JoinCoordinator;
pub const BoundedPool = resource.BoundedPool;
pub const DeliveryChannel = delivery.DeliveryChannel;
pub const QueryCache = query_cache.QueryCache;
pub const EntityTable = entity_store.EntityTable;
pub const SecondaryIndex = entity_store.SecondaryIndex;
pub const AutosaveQueue = persist.AutosaveQueue;
pub const OptimisticState = optimistic.OptimisticState;
pub const CommitLog = time_travel.CommitLog;
pub const Journal = journal.Journal;
pub const Key = ids.Key;
pub const Error = errors.Error;
pub const Phase = phase.Phase;

test {
    @import("std").testing.refAllDecls(@This());
}
