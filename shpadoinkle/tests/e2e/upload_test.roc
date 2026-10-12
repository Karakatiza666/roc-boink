# The upload example on the block host (a port of platform/tests/e2e/upload_test.roc):
# a real File behind the input, on_file_with gets its FileInfo, digest_file!
# hashes it with crypto.subtle, and post_file! sends it to POST /upload.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.11.1/GJz6pEptEAmK2FqGnzJQUhF9cymdiV3vwETDdCDevAZ1.tar.zst",
}

import playwright.Playwright exposing [assert!]
import Browser

# 79 bytes. The hex is the sha256sum of the same content.
content = "Joy streams these bytes straight from the browser. The wasm never copies them.\n"

content_sha256 = "sha256: 8c42a10b9677385bcd3ac511337917a9e2055f38cb54610727c38c5e90879995"

main! = |_args| {
	{ browser, page } = Browser.open!("upload", "#file")?

	page.set_input_files!(
		"#file",
		Buffers([{ name: "notes.txt", mime_type: "text/plain", buffer: Str.to_utf8(content) }]),
	)?
	assert!(page.find("#picked").has_text("picked: notes.txt (79 bytes, text/plain)"))?
	assert!(page.find("#hash").has_text(content_sha256))?

	page.find("#upload").click!()?
	assert!(page.find("#status").has_text("upload status 200"))?

	# digest! on bytes from Roc: sha256("abc").
	page.find("#hash-text").click!()?
	assert!(page.find("#text-hash").has_text("abc: ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))?

	law = Browser.law!(page)?
	if law != "ok 7" {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}
