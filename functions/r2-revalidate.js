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
// are stripped before asking R2. The header may list several validators,
// or "*"; any entry matching the current ETag (and "*" whenever the object
// exists) is a match. R2's onlyIf takes one ETag, so a list is resolved
// against the object's metadata first (revalidationPrecondition).

/**
 * Every validator an If-None-Match header lists, unquoted with W/ stripped;
 * "*" stays "*". [] when there is no header or nothing parses. The header
 * is a comma-separated list (RFC 9110 §13.1.2); a quoted tag may itself hold
 * a comma, so the list is tokenised, not split.
 */
export function revalidationEtags(request) {
	const header = request.headers.get("if-none-match");
	if (!header) return [];
	const out = [];
	for (const m of header.matchAll(/(?:W\/)?"([^"]*)"|([^\s,"]+)/g)) {
		const tag = m[1] !== undefined ? m[1] : m[2].replace(/^W\//, "");
		if (tag !== "") out.push(tag);
	}
	return out;
}

/**
 * The ETag to hand R2 as onlyIf.etagDoesNotMatch, or null for no
 * precondition. One validator (what a browser sends) goes straight to R2,
 * as before: no extra call. A list, or "*", needs the object's current
 * ETag, so the bucket is asked for its metadata (head(), no body) and the
 * match is decided here: "*" matches any existing object, a list matches
 * when any entry equals the current ETag. The matched ETag still goes to
 * R2 as the precondition, so an object replaced in between streams in
 * full. Fail-safe: no match, a missing object or a failed head() means no
 * precondition, and the whole object is sent.
 */
export async function revalidationPrecondition(bucket, key, request) {
	const tags = revalidationEtags(request);
	if (tags.length === 0) return null;
	if (tags.length === 1 && tags[0] !== "*") return tags[0];
	try {
		const head = await bucket.head(key);
		if (!head || typeof head.etag !== "string") return null;
		const current = head.etag.replace(/^W\//, "").replace(/^"(.*)"$/, "$1");
		return tags.includes("*") || tags.includes(current) ? current : null;
	} catch {
		return null;
	}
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
