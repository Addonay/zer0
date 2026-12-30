/* A libatspi client for scripts/verify_os_a11y.sh: reads zer0's
 * accessibility tree through the same library Orca uses, so the checks see
 * what a screen reader sees, caching and event handling included. The
 * libatspi development headers are not needed: the few entry points used
 * are declared below.
 *
 *   verify_os_a11y_client tree           print the zer0 application's tree
 *   verify_os_a11y_client do NAME MS     print the tree (filling libatspi's
 *                                        cache), DoAction(0) on the object
 *                                        called NAME, print events for MS
 *                                        milliseconds, then the tree again as
 *                                        the cache, kept current by those
 *                                        events alone, now has it
 *   verify_os_a11y_client listen MS      print events for MS milliseconds
 *   verify_os_a11y_client retree MS      print the tree, follow events for MS
 *                                        milliseconds, print the tree again:
 *                                        the second walk comes from the cache
 *                                        as the events left it
 *   verify_os_a11y_client gallery        on zer0-widgets: relations of the
 *                                        form field, EditableText edits and
 *                                        the announcement of its problem,
 *                                        Table and TableCell, Selection,
 *                                        Collection and attributes
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef int gboolean;
typedef struct { unsigned domain; int code; char *message; } GError;
typedef struct _AtspiAccessible AtspiAccessible;
typedef struct _AtspiStateSet AtspiStateSet;
typedef struct { int x, y, width, height; } AtspiRect;
/* GValue is two words of type plus two 8-byte data slots. */
typedef struct { unsigned long g_type; unsigned long long data[2]; } GValue;
typedef struct {
    char *type;
    AtspiAccessible *source;
    int detail1;
    int detail2;
    GValue any_data;
    AtspiAccessible *sender;
} AtspiEvent;
typedef struct _AtspiEventListener AtspiEventListener;
typedef struct _AtspiRelation AtspiRelation;
typedef struct _AtspiMatchRule AtspiMatchRule;
typedef struct { char *data; unsigned len; } GArray;

int atspi_init(void);
AtspiAccessible *atspi_get_desktop(int i);
int atspi_accessible_get_child_count(AtspiAccessible *, GError **);
AtspiAccessible *atspi_accessible_get_child_at_index(AtspiAccessible *, int, GError **);
char *atspi_accessible_get_name(AtspiAccessible *, GError **);
char *atspi_accessible_get_role_name(AtspiAccessible *, GError **);
char *atspi_accessible_get_toolkit_name(AtspiAccessible *, GError **);
int atspi_accessible_get_index_in_parent(AtspiAccessible *, GError **);
AtspiAccessible *atspi_accessible_get_parent(AtspiAccessible *, GError **);
AtspiStateSet *atspi_accessible_get_state_set(AtspiAccessible *);
gboolean atspi_state_set_contains(AtspiStateSet *, int);
void *atspi_accessible_get_action_iface(AtspiAccessible *);
void *atspi_accessible_get_text_iface(AtspiAccessible *);
void *atspi_accessible_get_value_iface(AtspiAccessible *);
void *atspi_accessible_get_component_iface(AtspiAccessible *);
gboolean atspi_action_do_action(void *, int, GError **);
char *atspi_action_get_action_name(void *, int, GError **);
char *atspi_text_get_text(void *, int, int, GError **);
double atspi_value_get_current_value(void *, GError **);
AtspiRect *atspi_component_get_extents(void *, int, GError **);
AtspiEventListener *atspi_event_listener_new_simple(void (*)(AtspiEvent *), void *);
gboolean atspi_event_listener_register(AtspiEventListener *, const char *, GError **);
GArray *atspi_accessible_get_relation_set(AtspiAccessible *, GError **);
int atspi_relation_get_relation_type(AtspiRelation *);
int atspi_relation_get_n_targets(AtspiRelation *);
AtspiAccessible *atspi_relation_get_target(AtspiRelation *, int);
char *atspi_accessible_get_description(AtspiAccessible *, GError **);
void *atspi_accessible_get_attributes(AtspiAccessible *, GError **);
void *atspi_accessible_get_editable_text_iface(AtspiAccessible *);
gboolean atspi_editable_text_insert_text(void *, int, const char *, int, GError **);
gboolean atspi_editable_text_delete_text(void *, int, int, GError **);
void *atspi_accessible_get_selection_iface(AtspiAccessible *);
int atspi_selection_get_n_selected_children(void *, GError **);
AtspiAccessible *atspi_selection_get_selected_child(void *, int, GError **);
void *atspi_accessible_get_table_iface(AtspiAccessible *);
int atspi_table_get_n_rows(void *, GError **);
int atspi_table_get_n_columns(void *, GError **);
AtspiAccessible *atspi_table_get_accessible_at(void *, int, int, GError **);
char *atspi_table_get_column_description(void *, int, GError **);
void *atspi_accessible_get_table_cell(AtspiAccessible *);
gboolean atspi_table_cell_get_position(void *, int *, int *, GError **);
void *atspi_accessible_get_collection_iface(AtspiAccessible *);
AtspiMatchRule *atspi_match_rule_new(AtspiStateSet *, int, void *, int, GArray *, int, GArray *, int, gboolean);
GArray *atspi_collection_get_matches(void *, AtspiMatchRule *, int, int, gboolean, GError **);
GArray *g_array_new(gboolean, gboolean, unsigned);
GArray *g_array_append_vals(GArray *, const void *, unsigned);
void *g_hash_table_lookup(void *, const void *);
const char *g_value_get_string(const GValue *);
gboolean g_main_context_iteration(void *, gboolean);
void g_object_unref(void *);
void g_free(void *);

enum { STATE_CHECKED = 4, STATE_ENABLED = 8, STATE_FOCUSABLE = 11, STATE_FOCUSED = 12 };

static void check(GError *err, const char *what) {
    if (err) {
        printf("fail %s: %s\n", what, err->message);
        exit(1);
    }
}

static AtspiAccessible *find_app(void) {
    AtspiAccessible *desktop = atspi_get_desktop(0);
    GError *err = NULL;
    int n = atspi_accessible_get_child_count(desktop, &err);
    check(err, "desktop child count");
    for (int i = 0; i < n; i++) {
        AtspiAccessible *app = atspi_accessible_get_child_at_index(desktop, i, &err);
        if (err || !app) { err = NULL; continue; }
        char *tk = atspi_accessible_get_toolkit_name(app, &err);
        if (!err && tk && strcmp(tk, "zer0") == 0) return app;
        err = NULL;
    }
    printf("fail no zer0 application on the desktop\n");
    exit(1);
}

static void print_node(AtspiAccessible *obj, int depth) {
    GError *err = NULL;
    char *name = atspi_accessible_get_name(obj, &err);
    check(err, "name");
    char *role = atspi_accessible_get_role_name(obj, &err);
    check(err, "role");
    AtspiStateSet *ss = atspi_accessible_get_state_set(obj);
    printf("node %d %s \"%s\"%s%s%s%s", depth, role, name,
           atspi_state_set_contains(ss, STATE_ENABLED) ? " enabled" : "",
           atspi_state_set_contains(ss, STATE_FOCUSABLE) ? " focusable" : "",
           atspi_state_set_contains(ss, STATE_FOCUSED) ? " focused" : "",
           atspi_state_set_contains(ss, STATE_CHECKED) ? " checked" : "");
    void *action = atspi_accessible_get_action_iface(obj);
    if (action) {
        char *an = atspi_action_get_action_name(action, 0, &err);
        check(err, "action name");
        printf(" action=%s", an);
        g_free(an);
        g_object_unref(action);
    }
    void *value = atspi_accessible_get_value_iface(obj);
    if (value) {
        printf(" value=%g", atspi_value_get_current_value(value, &err));
        check(err, "value");
        g_object_unref(value);
    }
    void *text = atspi_accessible_get_text_iface(obj);
    if (text) {
        char *t = atspi_text_get_text(text, 0, -1, &err);
        check(err, "text");
        printf(" text=\"%s\"", t);
        g_free(t);
        g_object_unref(text);
    }
    void *comp = atspi_accessible_get_component_iface(obj);
    if (comp) {
        AtspiRect *r = atspi_component_get_extents(comp, 1, &err);
        check(err, "extents");
        printf(" extents=%d,%d,%d,%d", r->x, r->y, r->width, r->height);
        g_free(r);
        g_object_unref(comp);
    }
    printf("\n");
    g_object_unref(ss);
    g_free(name);
    g_free(role);
}

static void walk(AtspiAccessible *obj, int depth, int *count) {
    GError *err = NULL;
    (*count)++;
    print_node(obj, depth);
    int n = atspi_accessible_get_child_count(obj, &err);
    check(err, "child count");
    for (int i = 0; i < n; i++) {
        AtspiAccessible *c = atspi_accessible_get_child_at_index(obj, i, &err);
        check(err, "child");
        if (atspi_accessible_get_index_in_parent(c, &err) != i) printf("check-fail index of child %d\n", i);
        check(err, "index in parent");
        AtspiAccessible *p = atspi_accessible_get_parent(c, &err);
        check(err, "parent");
        if (p != obj) printf("check-fail parent of child %d\n", i);
        g_object_unref(p);
        walk(c, depth + 1, count);
        g_object_unref(c);
    }
}

static AtspiAccessible *find_named(AtspiAccessible *obj, const char *want) {
    GError *err = NULL;
    char *name = atspi_accessible_get_name(obj, &err);
    int hit = !err && name && strcmp(name, want) == 0;
    g_free(name);
    if (hit) return obj;
    int n = atspi_accessible_get_child_count(obj, &err);
    for (int i = 0; !err && i < n; i++) {
        AtspiAccessible *c = atspi_accessible_get_child_at_index(obj, i, &err);
        if (err) break;
        AtspiAccessible *found = find_named(c, want);
        if (found) return found;
        g_object_unref(c);
    }
    return NULL;
}

static void on_event(AtspiEvent *e) {
    GError *err = NULL;
    char *name = e->source ? atspi_accessible_get_name(e->source, &err) : NULL;
    char *role = e->source ? atspi_accessible_get_role_name(e->source, &err) : NULL;
    if (strcmp(e->type, "object:announcement") == 0)
        printf("event %s %d %s \"%s\" says \"%s\"\n", e->type, e->detail1, role ? role : "?", name ? name : "?", g_value_get_string(&e->any_data));
    else
        printf("event %s %d %s \"%s\"\n", e->type, e->detail1, role ? role : "?", name ? name : "?");
    fflush(stdout);
    g_free(name);
    g_free(role);
}

static void listen_for(long ms) {
    static const char *types[] = { "object:state-changed", "object:property-change", "object:text-changed",
                                   "object:text-caret-moved", "object:children-changed", "object:announcement",
                                   "object:selection-changed", "focus:", "window:" };
    AtspiEventListener *l = atspi_event_listener_new_simple(on_event, NULL);
    for (unsigned i = 0; i < sizeof types / sizeof *types; i++) {
        GError *err = NULL;
        atspi_event_listener_register(l, types[i], &err);
        check(err, "register listener");
    }
    printf("listening\n");
    fflush(stdout);
    struct timespec t0, t;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    for (;;) {
        while (g_main_context_iteration(NULL, 0)) {}
        clock_gettime(CLOCK_MONOTONIC, &t);
        if ((t.tv_sec - t0.tv_sec) * 1000 + (t.tv_nsec - t0.tv_nsec) / 1000000 >= ms) break;
        struct timespec nap = { 0, 10 * 1000000 };
        nanosleep(&nap, NULL);
    }
}

/* The first object in pre-order with this role name and name. */
static AtspiAccessible *find_role_named(AtspiAccessible *obj, const char *want_role, const char *want) {
    GError *err = NULL;
    char *name = atspi_accessible_get_name(obj, &err);
    char *role = err ? NULL : atspi_accessible_get_role_name(obj, &err);
    int hit = !err && name && role && strcmp(name, want) == 0 && strcmp(role, want_role) == 0;
    g_free(name);
    g_free(role);
    if (hit) return obj;
    err = NULL;
    int n = atspi_accessible_get_child_count(obj, &err);
    for (int i = 0; !err && i < n; i++) {
        AtspiAccessible *c = atspi_accessible_get_child_at_index(obj, i, &err);
        if (err) break;
        AtspiAccessible *found = find_role_named(c, want_role, want);
        if (found) return found;
        g_object_unref(c);
    }
    return NULL;
}

static void print_name(const char *what, AtspiAccessible *obj) {
    GError *err = NULL;
    char *name = obj ? atspi_accessible_get_name(obj, &err) : NULL;
    char *role = obj && !err ? atspi_accessible_get_role_name(obj, &err) : NULL;
    printf("%s %s \"%s\"\n", what, role ? role : "null", name ? name : "");
    g_free(name);
    g_free(role);
}

static void gallery(AtspiAccessible *app) {
    GError *err = NULL;
    AtspiAccessible *field = find_role_named(app, "entry", "Display name");
    if (!field) {
        printf("fail no entry named \"Display name\"\n");
        exit(1);
    }
    GArray *rels = atspi_accessible_get_relation_set(field, &err);
    check(err, "relation set");
    for (unsigned i = 0; i < rels->len; i++) {
        AtspiRelation *rel = ((AtspiRelation **)rels->data)[i];
        int type = atspi_relation_get_relation_type(rel);
        for (int k = 0; k < atspi_relation_get_n_targets(rel); k++) {
            char what[32];
            snprintf(what, sizeof what, "relation %d", type);
            print_name(what, atspi_relation_get_target(rel, k));
        }
    }
    char *desc = atspi_accessible_get_description(field, &err);
    check(err, "description");
    printf("description \"%s\"\n", desc);
    g_free(desc);

    AtspiEventListener *l = atspi_event_listener_new_simple(on_event, NULL);
    atspi_event_listener_register(l, "object:announcement", &err);
    check(err, "register announcement listener");
    void *edit = atspi_accessible_get_editable_text_iface(field);
    if (!edit) {
        printf("fail the entry has no EditableText\n");
        exit(1);
    }
    printf("ok insert %d\n", atspi_editable_text_insert_text(edit, 0, "Ada", 3, &err));
    check(err, "insert text");
    listen_for(600);
    void *text = atspi_accessible_get_text_iface(field);
    char *t = atspi_text_get_text(text, 0, -1, &err);
    check(err, "text after insert");
    printf("text after insert \"%s\"\n", t);
    g_free(t);
    printf("ok delete %d\n", atspi_editable_text_delete_text(edit, 0, 3, &err));
    check(err, "delete text");
    listen_for(800);

    AtspiAccessible *table = find_role_named(app, "table", "Files");
    if (table) {
        void *ti = atspi_accessible_get_table_iface(table);
        printf("table rows=%d columns=%d", atspi_table_get_n_rows(ti, &err), atspi_table_get_n_columns(ti, &err));
        char *cd = atspi_table_get_column_description(ti, 0, &err);
        printf(" column0=\"%s\"\n", cd ? cd : "");
        g_free(cd);
        AtspiAccessible *cell = atspi_table_get_accessible_at(ti, 1, 0, &err);
        check(err, "accessible at");
        print_name("table cell at 1,0", cell);
        void *tc = cell ? atspi_accessible_get_table_cell(cell) : NULL;
        int row = -1, col = -1;
        if (tc) atspi_table_cell_get_position(tc, &row, &col, &err);
        check(err, "cell position");
        printf("cell position %d,%d\n", row, col);
    } else printf("fail no table named Files\n");

    AtspiAccessible *tree = find_role_named(app, "tree", "Files");
    if (tree) {
        void *sel = atspi_accessible_get_selection_iface(tree);
        int n = sel ? atspi_selection_get_n_selected_children(sel, &err) : -1;
        check(err, "selected children");
        printf("selection count %d\n", n);
        if (n > 0) {
            AtspiAccessible *child = atspi_selection_get_selected_child(sel, 0, &err);
            print_name("selected child", child);
            void *attrs = child ? atspi_accessible_get_attributes(child, &err) : NULL;
            if (attrs) {
                const char *pos = g_hash_table_lookup(attrs, "posinset");
                const char *size = g_hash_table_lookup(attrs, "setsize");
                printf("selected child attributes posinset=%s setsize=%s\n", pos ? pos : "-", size ? size : "-");
            }
        }
    } else printf("fail no tree named Files\n");

    AtspiAccessible *frame = atspi_accessible_get_child_at_index(app, 0, &err);
    check(err, "frame");
    void *coll = atspi_accessible_get_collection_iface(frame);
    if (coll) {
        GArray *roles = g_array_new(0, 0, sizeof(int));
        int heading = 83;
        g_array_append_vals(roles, &heading, 1);
        AtspiMatchRule *rule = atspi_match_rule_new(NULL, 1, NULL, 1, roles, 2, NULL, 1, 0);
        GArray *found = atspi_collection_get_matches(coll, rule, 1, 0, 1, &err);
        check(err, "collection matches");
        printf("collection headings %u\n", found->len);
        if (found->len > 0) print_name("first heading", ((AtspiAccessible **)found->data)[0]);
    } else printf("fail the frame has no Collection\n");
    printf("ok gallery\n");
}

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    setvbuf(stdout, NULL, _IOLBF, 0);
    if (atspi_init() < 0) {
        printf("fail atspi_init\n");
        return 1;
    }
    AtspiAccessible *app = find_app();
    int count = 0;
    if (strcmp(argv[1], "tree") == 0) {
        walk(app, 0, &count);
        printf("ok tree %d\n", count);
    } else if (strcmp(argv[1], "do") == 0 && argc >= 4) {
        walk(app, 0, &count);
        printf("ok tree %d\n", count);
        count = 0;
        AtspiAccessible *obj = find_named(app, argv[2]);
        if (!obj) {
            printf("fail no object named \"%s\"\n", argv[2]);
            return 1;
        }
        void *action = atspi_accessible_get_action_iface(obj);
        if (!action) {
            printf("fail \"%s\" has no Action interface\n", argv[2]);
            return 1;
        }
        GError *err = NULL;
        AtspiEventListener *l = atspi_event_listener_new_simple(on_event, NULL);
        atspi_event_listener_register(l, "object:property-change:accessible-name", &err);
        check(err, "register listener");
        gboolean ok = atspi_action_do_action(action, 0, &err);
        check(err, "DoAction");
        printf("ok do \"%s\" -> %d\n", argv[2], ok);
        listen_for(atol(argv[3]));
        walk(app, 0, &count);
        printf("ok tree %d\n", count);
    } else if (strcmp(argv[1], "retree") == 0 && argc >= 3) {
        walk(app, 0, &count);
        printf("ok tree %d\n", count);
        count = 0;
        listen_for(atol(argv[2]));
        walk(app, 0, &count);
        printf("ok tree %d\n", count);
    } else if (strcmp(argv[1], "gallery") == 0) {
        gallery(app);
    } else if (strcmp(argv[1], "listen") == 0 && argc >= 3) {
        listen_for(atol(argv[2]));
        printf("ok listen\n");
    } else return 2;
    return 0;
}
