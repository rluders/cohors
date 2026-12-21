class_name DomainNavigation
extends RefCounted
## DomainNavigation (M11-01): domain-aware path queries over the existing navigation backend contract
## (C-07). It owns no search of its own and adds no backend type: each registered MovementDomain is bound
## to a backend (several domains may share one when their spatial model really is the same), and a query
## runs on the backend of the domain the unit's NavigationProfile selects. Consequences:
##
##   - a path stays inside one domain: a ground query never sees water or air-only space, because the
##     ground backend does not contain it;
##   - a route changes domain only through a DomainConnector (ramp, shore access, landing pad, portal),
##     as legs: one backend path per domain, joined at the connector;
##   - every query is deterministic: domains and connectors are visited in sorted id order and ties on
##     cost break on the connector ids;
##   - a profile on the default ground domain with only a ground backend bound answers exactly what the
##     backend answers on its own.
##
## A route is an Array of legs, empty when there is none. A leg is
##   {"domain": StringName, "path": PackedVector2/3Array, "connector": StringName}
## where "connector" is the connector crossed after this leg ("" on the last leg).

const EMPTY_CONNECTOR := &""
## Cross-domain routes kept in the cache; the oldest entry is dropped beyond this.
const MAX_CACHED_ROUTES := 512

## Why a bind, a connector or a query is refused. OK is 0: always compare with Reason.OK explicitly.
enum Reason {
	OK,
	## The domain id is not in the registry.
	UNKNOWN_DOMAIN,
	## The domain is registered but has no navigation backend.
	UNBOUND,
	## The backend does not implement NavigationBackendContract.
	INVALID_BACKEND,
	## The dimension of the backend, connector or query does not suit the domain, profile or other side.
	DIMENSION_MISMATCH,
	## The connector is incomplete or invalid (see DomainConnector.get_warnings()).
	INVALID_CONNECTOR,
	## A connector with this id already exists.
	DUPLICATE_CONNECTOR,
}

var registry: MovementDomainRegistry

var _backends: Dictionary = {}
var _connectors: Dictionary = {}
var _connector_hooks: Dictionary = {}
var _connector_revision := 0
var _cache_revision := ""
var _route_cache: Dictionary = {}
var _cache_hits := 0
var _cache_misses := 0


func _init(domains: MovementDomainRegistry = null) -> void:
	registry = domains if domains != null else MovementDomainRegistry.new()


# --- Binding ---------------------------------------------------------------------------------

## Serves `domain_id` with `backend` (a prepared backend implementing NavigationBackendContract). Returns
## Reason.OK, or why it was refused: UNKNOWN_DOMAIN, INVALID_BACKEND, DIMENSION_MISMATCH.
func bind_backend(domain_id: StringName, backend: Object) -> Reason:
	var domain := registry.get_domain(domain_id)
	if domain == null:
		return Reason.UNKNOWN_DOMAIN
	if not NavigationBackendContract.missing_methods(backend).is_empty():
		return Reason.INVALID_BACKEND
	if not domain.accepts_dimension(backend.get_dimension()):
		return Reason.DIMENSION_MISMATCH
	_backends[domain_id] = backend
	_route_cache.clear()
	return Reason.OK


func get_backend(domain_id: StringName) -> Object:
	return _backends.get(domain_id)


## Adds a connector between two bound domains. Returns Reason.OK, or why it was refused: INVALID_CONNECTOR,
## DUPLICATE_CONNECTOR, UNBOUND (a side has no backend), DIMENSION_MISMATCH (a 2D domain cannot connect to
## a 3D one). Once added, editing the connector (cost, positions, direction) bumps the revision so cached
## routes are recomputed; its id cannot change and is restored with a warning.
func add_connector(connector: DomainConnector) -> Reason:
	if connector == null or not connector.is_valid():
		return Reason.INVALID_CONNECTOR
	if _connectors.has(connector.id):
		return Reason.DUPLICATE_CONNECTOR
	for side: StringName in [connector.from_domain, connector.to_domain]:
		if not _backends.has(side):
			return Reason.UNBOUND
	var dimension: int = _backends[connector.from_domain].get_dimension()
	if _backends[connector.to_domain].get_dimension() != dimension \
			or (connector.from_position is Vector2) != (dimension == SpatialDimension.DIM_2D):
		return Reason.DIMENSION_MISMATCH
	var hook := _on_connector_changed.bind(connector, connector.id)
	connector.changed.connect(hook)
	_connector_hooks[connector.id] = hook
	_connectors[connector.id] = connector
	_connector_revision += 1
	return Reason.OK


func remove_connector(id: StringName) -> bool:
	if not _connectors.has(id):
		return false
	var connector: DomainConnector = _connectors[id]
	if connector.changed.is_connected(_connector_hooks[id]):
		connector.changed.disconnect(_connector_hooks[id])
	_connector_hooks.erase(id)
	_connectors.erase(id)
	_connector_revision += 1
	return true


## Connector ids, sorted.
func connector_ids() -> Array[StringName]:
	var list: Array[StringName] = []
	for id: StringName in _connectors:
		list.append(id)
	list.sort_custom(MovementDomainRegistry.sort_ids)
	return list


# --- Validation ------------------------------------------------------------------------------

## Whether a query on `domain_id` can run: OK, UNKNOWN_DOMAIN or UNBOUND.
func validate_domain(domain_id: StringName) -> Reason:
	if not registry.has(domain_id):
		return Reason.UNKNOWN_DOMAIN
	if not _backends.has(domain_id):
		return Reason.UNBOUND
	return Reason.OK


## Whether a query from `from` with `profile` can run: the domain checks of validate_domain, then
## DIMENSION_MISMATCH when the profile's dimension, the position type and the domain backend disagree.
func validate_query(profile: NavigationProfile, from: Variant) -> Reason:
	var domain_id := domain_of(profile)
	var reason := validate_domain(domain_id)
	if reason != Reason.OK:
		return reason
	var dimension: int = _backends[domain_id].get_dimension()
	if profile.dimension != dimension or (from is Vector2) != (dimension == SpatialDimension.DIM_2D):
		return Reason.DIMENSION_MISMATCH
	return Reason.OK


## Text for a Reason, for logs and tools.
static func describe(reason: Reason) -> String:
	match reason:
		Reason.OK:
			return "ok"
		Reason.UNKNOWN_DOMAIN:
			return "the domain is not registered"
		Reason.UNBOUND:
			return "the domain has no navigation backend"
		Reason.INVALID_BACKEND:
			return "the backend does not implement NavigationBackendContract"
		Reason.DIMENSION_MISMATCH:
			return "the dimensions do not match"
		Reason.INVALID_CONNECTOR:
			return "the connector is invalid"
		Reason.DUPLICATE_CONNECTOR:
			return "a connector with this id already exists"
	return "unknown"


## The domain a unit's NavigationProfile selects.
static func domain_of(profile: NavigationProfile) -> StringName:
	return profile.domain if profile != null else &""


# --- Same-domain queries ---------------------------------------------------------------------

## The path inside the profile's domain only; an empty packed array (typed from `from`) when the query
## cannot run (see validate_query) or there is no path.
func find_path(profile: NavigationProfile, from: Variant, to: Variant) -> Variant:
	if validate_query(profile, from) != Reason.OK:
		return _empty_path(from)
	return _backends[domain_of(profile)].find_path(from, to)


## Batch form of find_path: queries are [from, to] pairs, results keep the order and are never null.
## One backend call when every query can run; otherwise the refused queries answer empty arrays.
func find_paths(profile: NavigationProfile, queries: Array) -> Array:
	var runnable := true
	for query: Variant in queries:
		if not (query is Array and query.size() == 2) or validate_query(profile, query[0]) != Reason.OK:
			runnable = false
			break
	if runnable:
		return _backends[domain_of(profile)].find_paths(queries)
	var results: Array = []
	for query: Variant in queries:
		results.append(find_path(profile, query[0], query[1]) if query is Array and query.size() == 2 else PackedVector3Array())
	return results


func is_reachable(profile: NavigationProfile, from: Variant, to: Variant) -> bool:
	return not find_path(profile, from, to).is_empty()


# --- Cross-domain routes ---------------------------------------------------------------------

## The cheapest route from `from` in `from_domain` to `to` in `to_domain`, crossing domains only through
## connectors. A same-domain route is a single leg and never uses a connector. Empty when unreachable.
func find_route(from_domain: StringName, from: Variant, to_domain: StringName, to: Variant) -> Array:
	if validate_domain(from_domain) != Reason.OK or validate_domain(to_domain) != Reason.OK:
		return []
	if from_domain == to_domain:
		return _single_leg(from_domain, _domain_path(from_domain, from, to))
	var key := "%s|%s|%s|%s" % [from_domain, var_to_str(from), to_domain, var_to_str(to)]
	var revision := get_revision()
	if revision != _cache_revision:
		_route_cache.clear()
		_cache_revision = revision
	var cached: Variant = _route_cache.get(key)
	if cached != null and cached.revision == revision:
		_cache_hits += 1
		return cached.route.duplicate(true)
	_cache_misses += 1
	var route := _search_route(from_domain, from, to_domain, to)
	_route_cache[key] = {"revision": revision, "route": route.duplicate(true)}
	if _route_cache.size() > MAX_CACHED_ROUTES:
		for oldest: String in _route_cache:
			_route_cache.erase(oldest)
			break
	return route


## Batch form: queries are [from_domain, from, to_domain, to]; results keep the order and are routes
## (empty for a malformed or unreachable query). Same-domain queries are answered with one backend
## find_paths call per domain.
func find_routes(queries: Array) -> Array:
	var results := _empty_results(queries.size(), [])
	var direct: Dictionary = {}
	for i in queries.size():
		var query: Variant = queries[i]
		if not (query is Array and query.size() == 4 and query[0] is StringName and query[2] is StringName):
			continue
		if query[0] == query[2]:
			if validate_domain(query[0]) == Reason.OK:
				if not direct.has(query[0]):
					direct[query[0]] = {"index": [], "pairs": []}
				direct[query[0]].index.append(i)
				direct[query[0]].pairs.append([query[1], query[3]])
		else:
			results[i] = find_route(query[0], query[1], query[2], query[3])
	var domains: Array = direct.keys()
	domains.sort_custom(MovementDomainRegistry.sort_ids)
	for domain_id: StringName in domains:
		var paths: Array = _backends[domain_id].find_paths(direct[domain_id].pairs)
		for k in paths.size():
			results[direct[domain_id].index[k]] = _single_leg(domain_id, paths[k])
	return results


## Every position of the route's legs joined in order (a connector's two ends are separate points);
## empty for an empty route, as a PackedVector2Array when `is_2d` and a PackedVector3Array otherwise.
static func flatten(route: Array, is_2d := false) -> Variant:
	if route.is_empty():
		return PackedVector2Array() if is_2d else PackedVector3Array()
	var joined: Variant = route[0].path.duplicate()
	for i in range(1, route.size()):
		joined.append_array(route[i].path)
	return joined


# --- Revision and cache ----------------------------------------------------------------------

## Opaque revision of everything a route depends on: each bound domain's backend revision plus the
## connector set. Compare with == only; cached routes are dropped when it changes.
func get_revision() -> String:
	var parts := PackedStringArray()
	var domains: Array = _backends.keys()
	domains.sort_custom(MovementDomainRegistry.sort_ids)
	for domain_id: StringName in domains:
		parts.append("%s=%s" % [domain_id, _backends[domain_id].get_revision()])
	parts.append("connectors=%d" % _connector_revision)
	return ";".join(parts)


## {"entries", "hits", "misses"} of the cross-domain route cache. The cache is cleared when the revision
## changes and holds at most MAX_CACHED_ROUTES routes (the oldest is dropped first).
func get_route_cache_stats() -> Dictionary:
	return {"entries": _route_cache.size(), "hits": _cache_hits, "misses": _cache_misses}


# --- Internals -------------------------------------------------------------------------------

func _on_connector_changed(connector: DomainConnector, registered_id: StringName) -> void:
	if connector.id != registered_id:
		push_warning("DomainNavigation: connector '%s' cannot change its id (to '%s'); restored" % [registered_id, connector.id])
		connector.id = registered_id  # emits changed again, which bumps the revision below
		return
	_connector_revision += 1


func _empty_path(from: Variant) -> Variant:
	return PackedVector2Array() if from is Vector2 else PackedVector3Array()


func _domain_path(domain_id: StringName, from: Variant, to: Variant) -> Variant:
	if validate_domain(domain_id) != Reason.OK:
		return _empty_path(from)
	return _backends[domain_id].find_path(from, to)


func _single_leg(domain_id: StringName, path: Variant) -> Array:
	return [] if path == null or path.is_empty() else [{"domain": domain_id, "path": path, "connector": EMPTY_CONNECTOR}]


func _empty_results(count: int, value: Variant) -> Array:
	var results: Array = []
	for i in count:
		results.append(value.duplicate() if value is Array else value)
	return results


func _usable(connector: DomainConnector) -> bool:
	return connector.is_valid() and _backends.has(connector.from_domain) and _backends.has(connector.to_domain)


func _search_route(from_domain: StringName, from: Variant, to_domain: StringName, to: Variant) -> Array:
	var state := {"best": [], "cost": INF, "key": "", "paths": {}, "ids": connector_ids()}
	_extend(state, from_domain, from, to_domain, to, [from_domain], [], 0.0)
	return state.best


## Depth-first over connector sequences that never revisit a domain; keeps the cheapest complete route,
## ties broken by the connector id sequence (so the result never depends on dictionary order). Branches
## already costlier than the best route are cut (costs are never negative). The legs to every candidate
## connector of a domain, and the final legs, are asked of the backend in one find_paths call each.
func _extend(state: Dictionary, domain_id: StringName, position: Variant, target_domain: StringName, target: Variant,
		visited: Array, legs: Array, cost: float) -> void:
	var options: Array[DomainConnector] = []
	var entry_queries: Array = []
	for id: StringName in state.ids:
		var connector: DomainConnector = _connectors[id]
		if _usable(connector) and connector.leaves(domain_id) and not visited.has(connector.other_side(domain_id)):
			options.append(connector)
			entry_queries.append([position, connector.entry_position(domain_id)])
	if options.is_empty():
		return
	var entry_paths := _batched_paths(state, domain_id, entry_queries)
	var final_queries: Array = []
	var final_options: Array[int] = []
	for i in options.size():
		var connector := options[i]
		if entry_paths[i].is_empty() or cost + _length(entry_paths[i]) + connector.cost > state.cost + 0.00001:
			continue
		if connector.other_side(domain_id) == target_domain:
			final_queries.append([connector.exit_position(domain_id), target])
			final_options.append(i)
	var final_paths := _batched_paths(state, target_domain, final_queries) if not final_queries.is_empty() else []
	for i in options.size():
		var connector := options[i]
		var entry_path: Variant = entry_paths[i]
		if entry_path.is_empty():
			continue
		var spent := cost + _length(entry_path) + connector.cost
		if spent > state.cost + 0.00001:
			continue
		var next_domain := connector.other_side(domain_id)
		var next_legs := legs.duplicate()
		next_legs.append({"domain": domain_id, "path": entry_path, "connector": connector.id})
		if next_domain == target_domain:
			var slot := final_options.find(i)
			if slot >= 0 and not final_paths[slot].is_empty():
				_offer(state, next_legs + [{"domain": next_domain, "path": final_paths[slot], "connector": EMPTY_CONNECTOR}], spent + _length(final_paths[slot]))
		else:
			_extend(state, next_domain, connector.exit_position(domain_id), target_domain, target, visited + [next_domain], next_legs, spent)


func _offer(state: Dictionary, route: Array, cost: float) -> void:
	var key := ",".join(route.map(func(leg: Dictionary) -> String: return String(leg.connector)))
	if cost < state.cost or (is_equal_approx(cost, state.cost) and key < state.key):
		state.best = route
		state.cost = cost
		state.key = key


## The paths of `queries` ([from, to] pairs) on `domain_id`'s backend, in order. Pairs already answered in
## this search are reused; the rest go to the backend in a single find_paths call.
func _batched_paths(state: Dictionary, domain_id: StringName, queries: Array) -> Array:
	var keys: Array[String] = []
	var missing: Array = []
	var missing_keys: Array[String] = []
	for query: Array in queries:
		var key := "%s|%s|%s" % [domain_id, var_to_str(query[0]), var_to_str(query[1])]
		keys.append(key)
		if not state.paths.has(key) and not missing_keys.has(key):
			missing_keys.append(key)
			missing.append(query)
	if not missing.is_empty():
		var answers: Array = _backends[domain_id].find_paths(missing)
		for i in missing.size():
			state.paths[missing_keys[i]] = answers[i] if i < answers.size() and answers[i] != null else _empty_path(missing[i][0])
	var results: Array = []
	for key in keys:
		results.append(state.paths[key])
	return results


static func _length(path: Variant) -> float:
	var total := 0.0
	for i in range(1, path.size()):
		total += path[i - 1].distance_to(path[i])
	return total
