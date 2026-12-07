-- « Qui est chaud ? » on a poll (#247): the poll's answers Gemma read as a yes. Their voters are the people who
-- said yes. NULL for a suggestion born of a message or a reaction, and for a poll's candidate Gemma has not read
-- yet. Additive only: a rolled-back binary ignores the column, but its « active » rule (no yes count) would also
-- offer a poll's suggestion read before its first yes vote, with nobody keen.
ALTER TABLE bijou_suggestions ADD COLUMN yes_option_ids UUID[];
