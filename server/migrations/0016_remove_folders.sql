-- Conversation folders are gone (#155): no route reads or writes them any more. Their data is
-- deleted now; the tables and `users.conversations_by_folder` are dropped by a later release,
-- because a rolled-back binary still queries them (deploy/README.md, « Migrations et retour arrière »).
DELETE FROM folder_items;
DELETE FROM folders;
UPDATE users SET conversations_by_folder = false WHERE conversations_by_folder;
DELETE FROM events WHERE type = 'folders.changed';
