-- Reference schema; implement and evolve with GRDB migrations, not a production migration.
PRAGMA foreign_keys = ON;
CREATE TABLE watched_folders(id TEXT PRIMARY KEY, bookmark_data BLOB NOT NULL, display_name TEXT NOT NULL, recursive INTEGER NOT NULL CHECK(recursive IN (0,1)), status TEXT NOT NULL, last_scan_at INTEGER);
CREATE TABLE documents(
 id TEXT PRIMARY KEY, title TEXT NOT NULL, file_name TEXT NOT NULL, mime_type TEXT NOT NULL,
 storage_mode TEXT NOT NULL CHECK(storage_mode IN ('imported','referenced')),
 relative_path TEXT, bookmark_data BLOB, watched_folder_id TEXT REFERENCES watched_folders(id) ON DELETE RESTRICT,
 file_resource_id TEXT, content_hash TEXT, file_size INTEGER NOT NULL CHECK(file_size>=0),
 index_status TEXT NOT NULL CHECK(index_status IN ('pending','processing','ready','failed','missing','stale','inaccessible','removing')),
 revision INTEGER NOT NULL DEFAULT 0, active_version_id TEXT, error_code TEXT,
 created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, last_indexed_at INTEGER,
 CHECK((storage_mode='imported' AND relative_path IS NOT NULL AND watched_folder_id IS NULL AND bookmark_data IS NULL) OR
 (storage_mode='referenced' AND (bookmark_data IS NOT NULL OR (watched_folder_id IS NOT NULL AND relative_path IS NOT NULL)))),
 FOREIGN KEY(id,active_version_id) REFERENCES document_versions(document_id,id) DEFERRABLE INITIALLY DEFERRED
);
CREATE TABLE document_versions(id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE, content_hash TEXT NOT NULL, parser_version TEXT NOT NULL, chunker_version TEXT NOT NULL, state TEXT NOT NULL CHECK(state IN ('staged','published','retired')), semantic_state TEXT NOT NULL CHECK(semantic_state IN ('none','partial','ready')), created_at INTEGER NOT NULL, UNIQUE(document_id,id));
CREATE TABLE document_pages(id INTEGER PRIMARY KEY, version_id TEXT NOT NULL REFERENCES document_versions(id) ON DELETE CASCADE, page_index INTEGER NOT NULL CHECK(page_index>=0), extracted_text TEXT NOT NULL, extraction_method TEXT NOT NULL, layout_json TEXT, UNIQUE(version_id,page_index));
CREATE TABLE chunks(id INTEGER PRIMARY KEY, version_id TEXT NOT NULL REFERENCES document_versions(id) ON DELETE CASCADE, chunk_index INTEGER NOT NULL CHECK(chunk_index>=0), page_start INTEGER, page_end INTEGER, heading TEXT, text TEXT NOT NULL CHECK(length(text)>0), token_count INTEGER NOT NULL CHECK(token_count>=0), content_hash TEXT NOT NULL, source_locator_json TEXT NOT NULL, UNIQUE(version_id,chunk_index), CHECK(page_start IS NULL OR (page_start>=0 AND page_end>=page_start)));
CREATE TABLE model_registry(id TEXT NOT NULL, revision TEXT NOT NULL, model_type TEXT NOT NULL, local_path TEXT, manifest_json TEXT NOT NULL, status TEXT NOT NULL, PRIMARY KEY(id,revision));
CREATE TABLE embeddings(chunk_id INTEGER NOT NULL REFERENCES chunks(id) ON DELETE CASCADE, model_id TEXT NOT NULL, model_revision TEXT NOT NULL, preprocessing_hash TEXT NOT NULL, dimensions INTEGER NOT NULL CHECK(dimensions>0), vector BLOB NOT NULL CHECK(length(vector)=dimensions*4), PRIMARY KEY(chunk_id,model_id,model_revision,preprocessing_hash), FOREIGN KEY(model_id,model_revision) REFERENCES model_registry(id,revision) ON DELETE CASCADE);
CREATE VIRTUAL TABLE chunks_fts USING fts5(text,heading,content='chunks',content_rowid='id',tokenize='unicode61 remove_diacritics 2');
CREATE TRIGGER chunks_ai AFTER INSERT ON chunks BEGIN INSERT INTO chunks_fts(rowid,text,heading) VALUES(new.id,new.text,new.heading); END;
CREATE TRIGGER chunks_ad AFTER DELETE ON chunks BEGIN INSERT INTO chunks_fts(chunks_fts,rowid,text,heading) VALUES('delete',old.id,old.text,old.heading); END;
CREATE TRIGGER chunks_au AFTER UPDATE ON chunks BEGIN INSERT INTO chunks_fts(chunks_fts,rowid,text,heading) VALUES('delete',old.id,old.text,old.heading); INSERT INTO chunks_fts(rowid,text,heading) VALUES(new.id,new.text,new.heading); END;
CREATE TABLE collections(id TEXT PRIMARY KEY,name TEXT NOT NULL,created_at INTEGER NOT NULL);
CREATE TABLE collection_documents(collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE, document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE, PRIMARY KEY(collection_id,document_id));
CREATE TABLE folder_exclusions(folder_id TEXT NOT NULL REFERENCES watched_folders(id) ON DELETE CASCADE, relative_path TEXT NOT NULL, file_resource_id TEXT, created_at INTEGER NOT NULL, PRIMARY KEY(folder_id,relative_path));
CREATE TABLE indexing_jobs(id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE, expected_revision INTEGER NOT NULL, state TEXT NOT NULL CHECK(state IN ('pending','running','retry_wait','completed','failed','cancelled')), stage TEXT NOT NULL, attempts INTEGER NOT NULL DEFAULT 0, progress REAL CHECK(progress BETWEEN 0 AND 1), lease_expires_at INTEGER, next_retry_at INTEGER, error_code TEXT, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL);
CREATE TABLE conversations(id TEXT PRIMARY KEY,title TEXT NOT NULL,scope_json TEXT NOT NULL,created_at INTEGER NOT NULL,updated_at INTEGER NOT NULL);
CREATE TABLE messages(id TEXT PRIMARY KEY,conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,role TEXT NOT NULL CHECK(role IN ('user','assistant')),content TEXT NOT NULL,model_id TEXT,status TEXT NOT NULL,created_at INTEGER NOT NULL);
-- Snapshot IDs deliberately survive retired-version GC; document removal explicitly deletes affected conversations first.
CREATE TABLE message_evidence(message_id TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE, document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE RESTRICT, version_id TEXT NOT NULL, chunk_id INTEGER NOT NULL, source_id TEXT NOT NULL, PRIMARY KEY(message_id,source_id));
CREATE TABLE message_citations(message_id TEXT NOT NULL,source_id TEXT NOT NULL,excerpt TEXT NOT NULL,locator_json TEXT NOT NULL,PRIMARY KEY(message_id,source_id),FOREIGN KEY(message_id,source_id) REFERENCES message_evidence(message_id,source_id) ON DELETE CASCADE);
CREATE TABLE app_settings(key TEXT PRIMARY KEY,value_json TEXT NOT NULL);
CREATE TABLE pending_file_cleanup(id TEXT PRIMARY KEY, managed_relative_path TEXT NOT NULL, created_at INTEGER NOT NULL, attempts INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_docs_status ON documents(index_status);
CREATE INDEX idx_docs_folder ON documents(watched_folder_id);
CREATE INDEX idx_versions_doc ON document_versions(document_id,state);
CREATE INDEX idx_chunks_version ON chunks(version_id);
CREATE INDEX idx_embeddings_model ON embeddings(model_id,model_revision,preprocessing_hash);
CREATE INDEX idx_jobs_state ON indexing_jobs(state,next_retry_at);
CREATE INDEX idx_members_doc ON collection_documents(document_id);
CREATE INDEX idx_evidence_doc ON message_evidence(document_id);
CREATE INDEX idx_messages_conversation ON messages(conversation_id,created_at);
-- Sample search: bind an escaped FTS query and enforce authorization in the repository as well.
-- SELECT c.id,c.text,d.title,bm25(chunks_fts) AS score FROM chunks_fts
-- JOIN chunks c ON c.id=chunks_fts.rowid JOIN document_versions v ON v.id=c.version_id
-- JOIN documents d ON d.active_version_id=v.id AND d.id=v.document_id
-- WHERE chunks_fts MATCH :query AND d.index_status='ready' AND v.state='published'
-- ORDER BY score,c.id LIMIT 20;
