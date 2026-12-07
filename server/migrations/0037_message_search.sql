-- Message search (#31, spec docs/superpowers/specs/2026-11-05-message-search-design.md): GET /search/messages and
-- the agents' search_messages. Additive only: a rolled-back binary ignores the function and the column (its INSERTs
-- and UPDATEs fill the column by themselves, it is generated).

-- The form the search compares, so that case and accents never matter (« cafe » finds « Café »), nor the
-- typographic apostrophe of the phones (« l'ami » finds « l’ami »), nor « oe » against « œ ». The apps fold the
-- same way to highlight what was found (shared cases: contract/cases/message_search.json). No extension needed
-- (unaccent and pg_trgm may be missing at the host). Decomposed before lower(): under a "C" ctype, lower() only
-- knows ASCII, so « É » must first become « E » + accent; « Œ Æ ẞ », which do not decompose, are lowered by hand.
CREATE FUNCTION bije_fold(t TEXT) RETURNS TEXT
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
    SELECT replace(replace(replace(translate(
        regexp_replace(lower(translate(normalize(t, NFD), 'ŒÆẞ', 'œæß')), '[̀-ͯ]', '', 'g'),
        U&'\2019\2018\02BC', ''''''''),
        'œ', 'oe'), 'æ', 'ae'), 'ß', 'ss')
$$;

-- The folded text, computed once per write rather than at each search: folding 200,000 messages takes about
-- 2 s, comparing the stored column about 0.25 s across all of them (measured on PostgreSQL 16, a few ms
-- within one conversation of 5,000 messages). Deleting a message empties its body, and so this column. The
-- transcripts of voice messages and the names of files are folded at search time: there are few of them.
-- A poll's or a Bijou card's body is the text older apps show (polls.rs, bijoux/text.rs): its last line,
-- « (Mets Bije à jour pour voter.) », is left out, or « pour » would find every poll and every card.
ALTER TABLE messages ADD COLUMN search_text TEXT GENERATED ALWAYS AS (bije_fold(
    CASE WHEN kind IN ('poll', 'bijou') THEN regexp_replace(body, '\n\(Mets Bije à jour pour [^)\n]*\)$', '') ELSE body END
)) STORED;
