# The upload example on the block host (a port of reference/joy/tests/e2e/upload_test.roc):
# a real File behind the input, on_file_with gets its FileInfo, digest_file!
# hashes it with crypto.subtle, and post_file! sends it to POST /upload.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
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
