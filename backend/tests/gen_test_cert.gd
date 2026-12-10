# Generates the LAN proxy's TEST certificate, using the engine's own crypto.
#
# Phase 2B.1 / checkpoint B: the proxy tests need a real TLS keypair, and this
# host has neither `cryptography`, the `OpenSSL` package, nor the `openssl`
# CLI (verified). What it does have is the same Crypto API the production
# plan (section 4.1) already relies on, so the test certificate is produced by
# exactly the code path that will later produce the real one - which makes
# this generator a rehearsal of it, not a detour.
#
# Run from Python (test_39_lan_proxy.ensure_test_cert):
#
#   Godot_console.exe --headless --path <temp project> --script res://gen.gd
#
# with NP_TEST_CERT_OUT set to the target directory. This script is COPIED
# into the temp project (res:// must be inside a real project), never run in
# place - the repository is not written to.
#
# CN=localhost on purpose: every test client connects to "localhost", so full
# chain AND hostname verification stay ON in the tests. The CN-vs-IP-literal
# question (plan 9.4) is the separate PoC in the trust store - not here.
extends SceneTree

const CERT_NAME := "proxy_test.crt"
const KEY_NAME := "proxy_test.key"

func _initialize() -> void:
	var out_dir := OS.get_environment("NP_TEST_CERT_OUT")
	if out_dir == "":
		push_error("gen_test_cert: NP_TEST_CERT_OUT is not set")
		quit(2)
		return

	var crypto := Crypto.new()
	var key := crypto.generate_rsa(2048)
	if key == null:
		push_error("gen_test_cert: RSA-2048 key generation failed")
		quit(3)
		return

	var now := Time.get_unix_time_from_system()
	# One year, same YYYYMMDDHHMMSS shape the engine's own defaults use.
	var cert := crypto.generate_self_signed_certificate(
		key,
		"CN=localhost,O=NewtonPlayground Test,C=PH",
		_stamp(now),
		_stamp(now + 365.0 * 24.0 * 3600.0))
	if cert == null:
		push_error("gen_test_cert: self-signed certificate generation failed")
		quit(4)
		return

	var err := DirAccess.make_dir_recursive_absolute(out_dir)
	if err != OK and not DirAccess.dir_exists_absolute(out_dir):
		push_error("gen_test_cert: cannot create output directory (error %d)" % err)
		quit(5)
		return

	var key_path := out_dir.path_join(KEY_NAME)
	var cert_path := out_dir.path_join(CERT_NAME)
	err = key.save(key_path)
	if err != OK:
		push_error("gen_test_cert: cannot save key to %s (error %d)" % [key_path, err])
		quit(6)
		return
	err = cert.save(cert_path)
	if err != OK:
		push_error("gen_test_cert: cannot save certificate to %s (error %d)" % [cert_path, err])
		quit(7)
		return

	print("gen_test_cert: wrote %s and %s" % [cert_path, key_path])
	quit(0)


func _stamp(unix_time: float) -> String:
	var when := Time.get_datetime_dict_from_unix_time(int(unix_time))
	return "%04d%02d%02d%02d%02d%02d" % [
		when.year, when.month, when.day, when.hour, when.minute, when.second
	]
