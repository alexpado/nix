#include <curl/curl.h>
#include <gio/gio.h>
#include <json-glib/json-glib.h>
#include <libsecret/secret.h>
#include <net/if.h>
#include <sys/socket.h>
#include <ifaddrs.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define RESOLVED "org.freedesktop.resolve1"
#define MANAGER RESOLVED ".Manager"
#define LINK RESOLVED ".Link"
#define NETWORK_MANAGER "org.freedesktop.NetworkManager"
#define DNS_MANAGER NETWORK_MANAGER ".DnsManager"

enum { DBUS_TIMEOUT_MS = 850, MAX_ITEMS = 48, MAX_FILE = 16384 };

static gboolean https_origin(const char *origin)
{
    g_autoptr(GUri) uri = g_uri_parse(origin, G_URI_FLAGS_NONE, NULL);
    return uri && g_strcmp0(g_uri_get_scheme(uri), "https") == 0
        && g_uri_get_host(uri) && *g_uri_get_host(uri)
        && !g_uri_get_userinfo(uri) && !g_uri_get_query(uri) && !g_uri_get_fragment(uri)
        && g_strcmp0(g_uri_get_path(uri), "") == 0 && g_uri_get_port(uri) != 0;
}

static int credential(const char *origin)
{
    g_autoptr(GDBusConnection) bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, NULL);
    g_autoptr(GVariant) owner = bus ? g_dbus_connection_call_sync(bus, "org.freedesktop.DBus",
        "/org/freedesktop/DBus", "org.freedesktop.DBus", "GetNameOwner",
        g_variant_new("(s)", "org.freedesktop.secrets"), G_VARIANT_TYPE("(s)"),
        G_DBUS_CALL_FLAGS_NO_AUTO_START, DBUS_TIMEOUT_MS, NULL, NULL) : NULL;
    if (!owner)
        return 12;
    g_autoptr(SecretService) service = secret_service_get_sync(SECRET_SERVICE_OPEN_SESSION, NULL, NULL);
    if (!service)
        return 12;

    g_autoptr(GHashTable) attrs = g_hash_table_new(g_str_hash, g_str_equal);
    g_hash_table_insert(attrs, "application", "alexpado-pihole");
    g_hash_table_insert(attrs, "origin", (gpointer)origin);
    g_autoptr(GError) error = NULL;
    GList *items = secret_service_search_sync(service, NULL, attrs, SECRET_SEARCH_ALL, NULL, &error);
    int status = 10;

    // Never ask Secret Service to unlock or prompt from a background poll.
    if (error || (items && items->next)) {
        status = 12;
    } else if (items) {
        SecretItem *item = items->data;
        if (secret_item_get_locked(item)) {
            status = 11;
        } else if (secret_item_load_secret_sync(item, NULL, NULL)) {
            g_autoptr(SecretValue) value = secret_item_get_secret(item);
            gsize length = 0;
            const char *password = value ? secret_value_get(value, &length) : NULL;
            status = 12;
            if (password && length && length <= 256 && !memchr(password, '\0', length)
                && g_utf8_validate(password, (gssize)length, NULL)) {
                status = fwrite(password, 1, length, stdout) == length ? 0 : 12;
            }
        } else {
            status = secret_item_get_locked(item) ? 11 : 12;
        }
    }
    g_list_free_full(items, g_object_unref);
    return status;
}

// Native Noctalia HTTP does not expose libcurl's connection error code.
// Diagnose only transport failures, with no HTTP request or credentials.
static int tls_probe(const char *origin)
{
    CURL *curl = curl_easy_init();
    if (!curl)
        return 12;
    curl_easy_setopt(curl, CURLOPT_URL, origin);
    curl_easy_setopt(curl, CURLOPT_PROTOCOLS_STR, "https");
    curl_easy_setopt(curl, CURLOPT_CONNECT_ONLY, 1L);
    curl_easy_setopt(curl, CURLOPT_TIMEOUT_MS, 3500L);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(curl, CURLOPT_SSL_VERIFYPEER, 1L);
    curl_easy_setopt(curl, CURLOPT_SSL_VERIFYHOST, 2L);
    curl_easy_setopt(curl, CURLOPT_CAINFO, "/etc/ssl/certs/ca-bundle.crt");
    const CURLcode result = curl_easy_perform(curl);
    curl_easy_cleanup(curl);
    switch (result) {
    case CURLE_SSL_CONNECT_ERROR:
    case CURLE_PEER_FAILED_VERIFICATION:
    case CURLE_SSL_CACERT_BADFILE:
    case CURLE_SSL_ISSUER_ERROR:
        return 13;
    case CURLE_OPERATION_TIMEDOUT:
        return 14;
    default:
        return 0;
    }
}

static char *read_bounded(const char *path)
{
    FILE *file = fopen(path, "re");
    if (!file)
        return NULL;
    char buffer[MAX_FILE + 1];
    size_t length = fread(buffer, 1, sizeof buffer, file);
    gboolean usable = !ferror(file) && length <= MAX_FILE && !memchr(buffer, '\0', length);
    fclose(file);
    return usable ? g_strndup(buffer, length) : NULL;
}

static char *normalize(const char *value, const char *interface, gboolean *loopback)
{
    g_auto(GStrv) parts = g_strsplit(value, "%", 2);
    g_autoptr(GInetAddress) address = parts[0] ? g_inet_address_new_from_string(parts[0]) : NULL;
    if (!address)
        return NULL;
    static const guint8 mapped[] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255 };
    if (g_inet_address_get_family(address) == G_SOCKET_FAMILY_IPV6
        && memcmp(g_inet_address_to_bytes(address), mapped, sizeof mapped) == 0) {
        if (parts[1])
            return NULL;
        GInetAddress *ipv4 = g_inet_address_new_from_bytes(
            g_inet_address_to_bytes(address) + sizeof mapped, G_SOCKET_FAMILY_IPV4);
        g_object_unref(address);
        address = ipv4;
    }
    *loopback = g_inet_address_get_is_loopback(address);
    if (g_inet_address_get_is_any(address) || g_inet_address_get_is_multicast(address))
        return NULL;
    g_autofree char *normalized = g_inet_address_to_string(address);
    const gboolean link_local_v6 = g_inet_address_get_family(address) == G_SOCKET_FAMILY_IPV6
        && g_inet_address_get_is_link_local(address);
    if (parts[1] && !link_local_v6)
        return NULL;
    if (!link_local_v6)
        return g_steal_pointer(&normalized);

    const char *scope = parts[1] ? parts[1] : interface;
    if (!scope || !*scope || strlen(scope) >= IF_NAMESIZE
        || strspn(scope, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.") != strlen(scope))
        return NULL;
    char ifname[IF_NAMESIZE];
    if (strspn(scope, "0123456789") == strlen(scope)) {
        guint64 index = g_ascii_strtoull(scope, NULL, 10);
        if (index > G_MAXUINT || !if_indextoname((unsigned int)index, ifname))
            return NULL;
        scope = ifname;
    }
    return g_strdup_printf("%s%%%s", normalized, scope);
}

static void member(JsonBuilder *json, const char *key, const char *value)
{
    json_builder_set_member_name(json, key);
    json_builder_add_string_value(json, value);
}

static void flag(JsonBuilder *json, const char *key, gboolean value)
{
    json_builder_set_member_name(json, key);
    json_builder_add_boolean_value(json, value);
}

static void array(JsonBuilder *json, const char *key, GPtrArray *items)
{
    json_builder_set_member_name(json, key);
    json_builder_begin_array(json);
    for (guint i = 0; i < items->len; i++)
        json_builder_add_string_value(json, g_ptr_array_index(items, i));
    json_builder_end_array(json);
}

static void scope(JsonBuilder *json, const char *name, gboolean default_route, GPtrArray *addresses, GPtrArray *domains)
{
    json_builder_begin_object(json);
    member(json, "interface", name);
    flag(json, "defaultRoute", default_route);
    array(json, "addresses", addresses);
    array(json, "domains", domains);
    json_builder_end_object(json);
}

static void emit(JsonBuilder *json)
{
    g_autoptr(JsonNode) root = json_builder_get_root(json);
    g_autofree char *data = json_to_string(root, FALSE);
    puts(data);
}

static GVariant *property(GDBusConnection *bus, const char *service, const char *path, const char *interface,
                          const char *key, const GVariantType *type)
{
    g_autoptr(GVariant) result = bus ? g_dbus_connection_call_sync(bus, service, path,
        "org.freedesktop.DBus.Properties", "Get", g_variant_new("(ss)", interface, key), G_VARIANT_TYPE("(v)"),
        G_DBUS_CALL_FLAGS_NO_AUTO_START, DBUS_TIMEOUT_MS, NULL, NULL) : NULL;
    if (!result)
        return NULL;
    GVariant *value;
    g_variant_get(result, "(v)", &value);
    if (g_variant_is_of_type(value, type))
        return value;
    g_variant_unref(value);
    return NULL;
}

static GVariant *network_manager_mode(GDBusConnection *bus)
{
    return property(bus, NETWORK_MANAGER, "/org/freedesktop/NetworkManager/DnsManager",
                    DNS_MANAGER, "Mode", G_VARIANT_TYPE_STRING);
}

static gboolean nss_dns(gboolean *uses_resolved)
{
    g_autofree char *config = read_bounded("/etc/nsswitch.conf");
    if (!config)
        return FALSE;
    g_auto(GStrv) lines = g_strsplit(config, "\n", -1);
    for (guint i = 0; lines[i]; i++) {
        char *line = g_strstrip(lines[i]);
        if (!g_str_has_prefix(line, "hosts:"))
            continue;
        char *comment = strchr(line, '#');
        if (comment)
            *comment = '\0';
        g_auto(GStrv) tokens = g_strsplit_set(line + 6, " \t", -1);
        gboolean dns = FALSE, resolved = FALSE, resolved_first = FALSE;
        gboolean resolve_return = FALSE, after_resolve = FALSE, action = FALSE;
        for (guint j = 0; tokens[j]; j++) {
            const char *token = tokens[j];
            if (!*token)
                continue;
            if (action || *token == '[') {
                if (after_resolve && g_str_equal(token, "[!UNAVAIL=return]"))
                    resolve_return = TRUE;
                action = strchr(token, ']') == NULL;
                after_resolve = FALSE;
                continue;
            }
            after_resolve = g_str_equal(token, "resolve");
            if (after_resolve) {
                resolved = TRUE;
                resolved_first = !dns;
            } else if (g_str_equal(token, "dns")) {
                dns = TRUE;
            } else if (!g_str_has_prefix(token, "mdns") && !g_str_equal(token, "files")
                && !g_str_equal(tokens[j], "myhostname") && !g_str_equal(tokens[j], "mymachines"))
                return FALSE;
        }
        if (action || (resolved && dns && !(resolved_first && resolve_return)))
            return FALSE;
        *uses_resolved = resolved;
        return resolved || dns;
    }
    return FALSE;
}

static gboolean direct_dns(GPtrArray *addresses, gboolean *uses_resolved)
{
    g_autofree char *config = read_bounded("/etc/resolv.conf");
    if (!config)
        return FALSE;
    gboolean stub = FALSE;
    guint count = 0;
    g_auto(GStrv) lines = g_strsplit(config, "\n", -1);
    for (guint i = 0; lines[i]; i++) {
        char *line = g_strstrip(lines[i]);
        if (!g_str_has_prefix(line, "nameserver") || !g_ascii_isspace(line[10]))
            continue;
        // The glibc resolver uses at most MAXNS (3) entries.
        if (++count > 3)
            break;
        char *address = g_strstrip(line + 10);
        address[strcspn(address, " \t\r#;")] = '\0';
        if (g_str_equal(address, "127.0.0.53") || g_str_equal(address, "127.0.0.54")) {
            stub = TRUE;
            continue;
        }
        gboolean loopback;
        char *normalized = normalize(address, NULL, &loopback);
        if (!normalized || loopback) {
            g_free(normalized);
            return FALSE;
        }
        g_ptr_array_add(addresses, normalized);
    }
    *uses_resolved = stub && addresses->len == 0;
    return *uses_resolved || (addresses->len > 0 && !stub);
}

static gboolean active_link(int index, char name[IF_NAMESIZE], gboolean *active)
{
    struct ifaddrs *interfaces;
    if (!if_indextoname((unsigned int)index, name) || getifaddrs(&interfaces) != 0)
        return FALSE;
    gboolean found = FALSE;
    for (const struct ifaddrs *entry = interfaces; entry; entry = entry->ifa_next) {
        if (g_str_equal(entry->ifa_name, name)) {
            found = TRUE;
            *active = (entry->ifa_flags & IFF_UP) && (entry->ifa_flags & IFF_RUNNING);
            break;
        }
    }
    freeifaddrs(interfaces);
    return found;
}

static gboolean resolved_scope(JsonBuilder *json, GDBusConnection *bus, GVariant *dns, GVariant *domains, int index)
{
    char name[IF_NAMESIZE] = "global";
    gboolean default_route = TRUE;
    if (index > 0) {
        gboolean active;
        if (!active_link(index, name, &active))
            return FALSE;
        if (!active)
            return TRUE;
        g_autofree char *path = g_strdup_printf("/org/freedesktop/resolve1/link/_%d", index);
        g_autoptr(GVariant) route = property(bus, RESOLVED, path, LINK, "DefaultRoute", G_VARIANT_TYPE_BOOLEAN);
        if (!route)
            return FALSE;
        default_route = g_variant_get_boolean(route);
    }

    g_autoptr(GPtrArray) addresses = g_ptr_array_new_with_free_func(g_free);
    g_autoptr(GPtrArray) routes = g_ptr_array_new_with_free_func(g_free);
    GVariantIter iter;
    GVariant *bytes;
    gint32 link, family;
    guint16 port;
    const char *server_name;
    g_variant_iter_init(&iter, dns);
    while (g_variant_iter_next(&iter, "(ii@ayq&s)", &link, &family, &bytes, &port, &server_name)) {
        g_autoptr(GVariant) data = bytes;
        if (link != index)
            continue;
        gsize length;
        const guint8 *value = g_variant_get_fixed_array(data, &length, 1);
        if (!((family == AF_INET && length == 4) || (family == AF_INET6 && length == 16)))
            return FALSE;
        // This monitor identifies configured resolvers by address, not alternate ports.
        if (port != 0 && port != 53 && port != 853)
            return FALSE;
        g_autoptr(GInetAddress) address = g_inet_address_new_from_bytes(value,
            family == AF_INET ? G_SOCKET_FAMILY_IPV4 : G_SOCKET_FAMILY_IPV6);
        g_autofree char *text = g_inet_address_to_string(address);
        gboolean loopback;
        char *normalized = normalize(text, index > 0 ? name : NULL, &loopback);
        if (!normalized || loopback) {
            g_free(normalized);
            return FALSE;
        }
        g_ptr_array_add(addresses, normalized);
    }

    const char *domain;
    gboolean route_only;
    g_variant_iter_init(&iter, domains);
    while (g_variant_iter_next(&iter, "(i&sb)", &link, &domain, &route_only)) {
        if (link != index)
            continue;
        if (!*domain || strlen(domain) > 253
            || strspn(domain, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.") != strlen(domain))
            return FALSE;
        // Both search and route-only domains participate in routing.
        g_ptr_array_add(routes, g_strdup(domain));
    }
    if (addresses->len || routes->len)
        scope(json, name, default_route, addresses, routes);
    return TRUE;
}

static gboolean resolved_dns(JsonBuilder *json, GDBusConnection *bus)
{
    const char *path = "/org/freedesktop/resolve1";
    const GVariantType *dns_type = G_VARIANT_TYPE("a(iiayqs)");
    g_autoptr(GVariant) dns = property(bus, RESOLVED, path, MANAGER, "DNSEx", dns_type);
    g_autoptr(GVariant) fallback = property(bus, RESOLVED, path, MANAGER, "FallbackDNSEx", dns_type);
    g_autoptr(GVariant) domains = property(bus, RESOLVED, path, MANAGER, "Domains", G_VARIANT_TYPE("a(isb)"));
    if (!dns || !fallback || !domains || g_variant_n_children(dns) > MAX_ITEMS
        || g_variant_n_children(domains) > MAX_ITEMS || g_variant_n_children(fallback) > MAX_ITEMS)
        return FALSE;

    g_autoptr(GHashTable) indexes = g_hash_table_new(g_direct_hash, g_direct_equal);
    GVariant *lists[] = { dns, domains };
    for (guint i = 0; i < G_N_ELEMENTS(lists); i++) {
        for (gsize j = 0; j < g_variant_n_children(lists[i]); j++) {
            g_autoptr(GVariant) item = g_variant_get_child_value(lists[i], j);
            gint32 index;
            g_variant_get_child(item, 0, "i", &index);
            if (index < 0)
                return FALSE;
            if (index > 0)
                g_hash_table_add(indexes, GINT_TO_POINTER(index));
        }
    }
    member(json, "source", "systemd-resolved");
    json_builder_set_member_name(json, "scopes");
    json_builder_begin_array(json);
    if (!resolved_scope(json, bus, dns, domains, 0))
        return FALSE;
    g_autoptr(GList) keys = g_hash_table_get_keys(indexes);
    for (GList *key = keys; key; key = key->next) {
        if (!resolved_scope(json, bus, dns, domains, GPOINTER_TO_INT(key->data)))
            return FALSE;
    }
    json_builder_end_array(json);
    json_builder_set_member_name(json, "fallback");
    json_builder_begin_array(json);
    g_autoptr(GVariant) no_domains = g_variant_ref_sink(g_variant_new_array(G_VARIANT_TYPE("(isb)"), NULL, 0));
    if (!resolved_scope(json, bus, fallback, no_domains, 0))
        return FALSE;
    json_builder_end_array(json);
    return TRUE;
}

static int dns(int argc, char **argv)
{
    g_autoptr(GPtrArray) targets = g_ptr_array_new_with_free_func(g_free);
    g_autoptr(GPtrArray) addresses = g_ptr_array_new_with_free_func(g_free);
    g_autoptr(GPtrArray) no_domains = g_ptr_array_new();
    g_autoptr(JsonBuilder) json = json_builder_new();
    json_builder_begin_object(json);

    for (int i = 0; i < argc; i++) {
        gboolean loopback;
        char *normalized = normalize(argv[i], NULL, &loopback);
        if (!normalized || loopback) {
            g_free(normalized);
            member(json, "error", "invalid-addresses");
            goto result;
        }
        g_ptr_array_add(targets, normalized);
    }
    if (targets->len == 0) {
        member(json, "error", "missing-addresses");
        goto result;
    }

    gboolean nss_resolved = FALSE, stub = FALSE;
    if (!nss_dns(&nss_resolved) || (!nss_resolved && !direct_dns(addresses, &stub))) {
        member(json, "error", "resolver-unknown");
        goto result;
    }
    {
        g_autoptr(GDBusConnection) bus = g_bus_get_sync(G_BUS_TYPE_SYSTEM, NULL, NULL);
        g_autoptr(GVariant) manager_mode = network_manager_mode(bus);
        const char *mode = manager_mode ? g_variant_get_string(manager_mode, NULL) : "";
        char *resolver_file = stub ? realpath("/etc/resolv.conf", NULL) : NULL;
        gboolean resolved_stub = stub && (g_str_equal(mode, "systemd-resolved")
            || g_strcmp0(resolver_file, "/run/systemd/resolve/stub-resolv.conf") == 0
            || g_strcmp0(resolver_file, "/usr/lib/systemd/resolv.conf") == 0);
        free(resolver_file);

        array(json, "targets", targets);
        if (nss_resolved || resolved_stub) {
            // Discard the partial tree on an ambiguous or changed D-Bus snapshot.
            if (!resolved_dns(json, bus)) {
                puts("{\"error\":\"resolver-unknown\"}");
                return 0;
            }
        } else if (stub || (*mode && !g_str_equal(mode, "default") && !g_str_equal(mode, "none"))) {
            member(json, "error", "resolver-unknown");
        } else {
            // The final flat list already incorporates NetworkManager's DNS
            // priorities and any other resolvconf inputs, including VPNs.
            member(json, "source", "resolv.conf");
            json_builder_set_member_name(json, "scopes");
            json_builder_begin_array(json);
            scope(json, "system", TRUE, addresses, no_domains);
            json_builder_end_array(json);
        }
    }
result:
    json_builder_end_object(json);
    emit(json);
    return 0;
}

int main(int argc, char **argv)
{
    if (argc >= 2 && argc <= 18 && g_str_equal(argv[1], "dns"))
        return dns(argc - 2, argv + 2);
    if (argc == 3 && strlen(argv[2]) <= 300 && https_origin(argv[2])) {
        if (g_str_equal(argv[1], "credential"))
            return credential(argv[2]);
        if (g_str_equal(argv[1], "tls"))
            return tls_probe(argv[2]);
    }
    return 12;
}
