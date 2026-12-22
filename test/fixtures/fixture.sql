-- One row per input class the codec must handle; txt and bin hold the same bytes where that makes sense.
CREATE TABLE fixture AS
SELECT *
FROM (VALUES
	(1, 'hello world', 'hello world'::BLOB),
	(2, '', ''::BLOB),
	(3, NULL, NULL),
	(4, 'héllo wörld ✓ 日本語', encode('héllo wörld ✓ 日本語')),
	(5, '\x41 is not A', '\x00\x01\x7F\x80\xFE\xFF'::BLOB),
	(6, repeat('abc', 1000000), encode(repeat('abc', 1000000))),
	(7, (SELECT string_agg(md5(i::VARCHAR), '') FROM range(20000) t(i)),
	    (SELECT encode(string_agg(md5(i::VARCHAR), '')) FROM range(20000) t(i)))
) t(id, txt, bin);
