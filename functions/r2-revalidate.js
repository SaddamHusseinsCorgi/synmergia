// Conditional GET for the R2-streamed engine files (Pages Functions).
//
// A browser holding game.wasm past its one-day TTL revalidates with
// If-None-Match. The Functions used to ignore it and stream the whole
// object again (37 MiB raw, ~9.8 MB brotli) even when nothing changed.
// R2 evaluates the precondition itself: get() with
// onlyIf.etagDoesNotMatch returns the object's metadata WITHOUT a body
// when the ETag matches, and the Function answers 304.
//
// Cloudflare weakens the ETag (W/"...") when it compresses the response
// on the way out, so the browser sends back the weak form; If-None-Match
// uses weak comparison (RFC 9110 §13.1.2), so the W/ prefix and quotes
// are stripped before asking R2.

/** The ETag a conditional request revalidates, unquoted; null when none. */
export function revalidationEtag(request) {
	const header = request.headers.get("if-none-match");
	if (!header) return null;
	const first = header.split(",")[0].trim();
	if (first === "" || first === "*") return null;
	return first.replace(/^W\//, "").replace(/^"(.*)"$/, "$1");
}

/** bucket.get() options: the byte range and the revalidation precondition. */
export function r2GetOptions(range, etag) {
	const opts = {};
	if (range) opts.range = range;
	if (etag) opts.onlyIf = { etagDoesNotMatch: etag };
	return opts;
}

/** True when R2 answered a met precondition: metadata, no body -> 304. */
export function isNotModified(object) {
	return object !== null && object.body === undefined;
}
