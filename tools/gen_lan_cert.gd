# Generates the private-LAN certificate pair for Phase 2B (plan section 4.1),
# using the engine's own crypto - the same Crypto code path that produced the
# Phase 2B.1 test certificate (backend/tests/gen_test_cert.gd) and the PoC
# leaves that proved CN-vs-IP validation (report PHASE2B_1, checkpoint C).
#
# Run from the workspace root (plan section 5-E):
#
#   $env:NP_LAN_IP = "192.168.1.81"
#   Godot_console.exe --headless --path <project> --script res://tools/gen_lan_cert.gd
#
# Writes (refuses to overwrite an existing output unless --force):
#   backend/tmp/lan_tls/lan_server.key   PEM private key - PC only, gitignored
#   backend/tmp/lan_tls/lan_server.crt   PEM served by lan_proxy (NP_TLS_CERT)
#   certs/lan.crt                        byte-identical PUBLIC copy - the file
#                                        network/tls/certificate_bundle_override
#                                        points at, in the dev export only
#
# CN = the exact LAN IP literal, no SAN (the generator cannot emit one): the
# documented CN-fallback path the Phase 2B.1 PoC exercised (P+ passed, N2
# enforced). The private key never leaves this machine; certs/ carries the
# public certificate only.
extends SceneTree

const KEY_PATH := "res://backend/tmp/lan_tls/lan_server.key"
const CERT_PATH := "res://backend/tmp/lan_tls/lan_server.crt"
const PUBLIC_PATH := "res://certs/lan.crt"
const ISSUER := "CN=%s,O=Newton's Playground LAN Dev,C=PH"


func _initialize() -> void:
	var ip := OS.get_environment("NP_LAN_IP")
	if not _is_dotted_quad(ip):
		push_error("gen_lan_cert: NP_LAN_IP must be a dotted-quad IPv4 (got '%s')" % ip)
		quit(2)
		return

	var force := "--force" in OS.get_cmdline_args()
	for path in [KEY_PATH, CERT_PATH, PUBLIC_PATH]:
		if FileAccess.file_exists(path) and not force:
			push_error("gen_lan_cert: %s exists - refusing to overwrite (pass --force)" % path)
			quit(3)
			return

	var crypto := Crypto.new()
	var key := crypto.generate_rsa(2048)
	if key == null:
		push_error("gen_lan_cert: RSA-2048 key generation failed")
		quit(4)
		return

	# One year max (plan section 6); same YYYYMMDDHHMMSS shape as gen_test_cert.
	var now := Time.get_unix_time_from_system()
	var not_before := _stamp(now)
	var not_after := _stamp(now + 365.0 * 24.0 * 3600.0)
	var cert := crypto.generate_self_signed_certificate(
		key, ISSUER % ip, not_before, not_after)
	if cert == null:
		push_error("gen_lan_cert: self-signed certificate generation failed")
		quit(5)
		return

	for dir_path in ["res://backend/tmp/lan_tls", "res://certs"]:
		var abs_dir := ProjectSettings.globalize_path(dir_path)
		var err := DirAccess.make_dir_recursive_absolute(abs_dir)
		if err != OK and not DirAccess.dir_exists_absolute(abs_dir):
			push_error("gen_lan_cert: cannot create %s (error %d)" % [abs_dir, err])
			quit(6)
			return

	var err := key.save(ProjectSettings.globalize_path(KEY_PATH))
	if err != OK:
		push_error("gen_lan_cert: cannot save key (error %d)" % err)
		quit(7)
		return
	err = cert.save(ProjectSettings.globalize_path(CERT_PATH))
	if err != OK:
		push_error("gen_lan_cert: cannot save certificate (error %d)" % err)
		quit(8)
		return

	# The public copy is a byte-for-byte copy of the served certificate, so
	# what the APK trusts is exactly what the proxy presents (verified in the
	# Phase 2B.2 battery by hash).
	var served := FileAccess.get_file_as_bytes(CERT_PATH)
	if served.is_empty():
		push_error("gen_lan_cert: cannot read back %s" % CERT_PATH)
		quit(9)
		return
	var out := FileAccess.open(PUBLIC_PATH, FileAccess.WRITE)
	if out == null:
		push_error("gen_lan_cert: cannot write %s" % PUBLIC_PATH)
		quit(10)
		return
	out.store_buffer(served)
	out.close()

	print("gen_lan_cert: CN=%s not_before=%s not_after=%s" % [ip, not_before, not_after])
	print("gen_lan_cert: wrote %s" % ProjectSettings.globalize_path(KEY_PATH))
	print("gen_lan_cert: wrote %s" % ProjectSettings.globalize_path(CERT_PATH))
	print("gen_lan_cert: wrote %s (%d bytes, public copy)" % [
		ProjectSettings.globalize_path(PUBLIC_PATH), served.size()])
	quit(0)


func _is_dotted_quad(value: String) -> bool:
	var parts := value.split(".")
	if parts.size() != 4:
		return false
	for part in parts:
		if part.is_empty() or not part.is_valid_int():
			return false
		var octet := int(part)
		if octet < 0 or octet > 255 or str(octet) != part:
			return false
	return true


func _stamp(unix_time: float) -> String:
	var when := Time.get_datetime_dict_from_unix_time(int(unix_time))
	return "%04d%02d%02d%02d%02d%02d" % [
		when.year, when.month, when.day, when.hour, when.minute, when.second
	]
