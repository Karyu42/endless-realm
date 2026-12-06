extends SceneTree
## Child process for the ledger database tests (test_ledger_sqlite.gd).
##   godot --headless --path client -s res://tests/support/ledger_db_child.gd -- MODE DB_PATH
## hold   creates or opens DB_PATH, keeps it open, writes DB_PATH.ready, and
##        exits once DB_PATH.release exists (or after 60 s).
## crash  opens DB_PATH and kills itself in the middle of a ledger write,
##        after the rows are written and before COMMIT.

const LIFETIME_MSEC: int = 60000


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		quit(2)
		return
	var store := SqliteLedgerStore.open(args[1], true)
	if not store.available:
		quit(3)
		return
	match args[0]:
		"hold":
			_hold(args[1])
		"crash":
			_crash(store)
		_:
			quit(2)


func _hold(db_path: String) -> void:
	var f := FileAccess.open(db_path + ".ready", FileAccess.WRITE)
	f.store_string("ready")
	f.close()
	var until: int = Time.get_ticks_msec() + LIFETIME_MSEC
	while Time.get_ticks_msec() < until and not FileAccess.file_exists(db_path + ".release"):
		OS.delay_msec(20)
	quit(0)


func _crash(store: SqliteLedgerStore) -> void:
	var ledger := HostLedger.new(DataCatalog.load_default())
	ledger.use_persistent(store)
	ledger.open_wallet("crash-profile", HostLedger.MODE_STANDARD)
	store.persist_fault_hook = func(_where: String) -> bool:
		OS.kill(OS.get_process_id())
		return false
	ledger.grant("crash-profile", HostLedger.MODE_STANDARD, HostLedger.DUST, 777, "crash-req")
	quit(4)
