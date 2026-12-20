CREATE TABLE IF NOT EXISTS custody_operation_receipts (
    operation_id TEXT NOT NULL PRIMARY KEY,
    operation_type TEXT NOT NULL,
    actor_user_id TEXT,
    request_sha256 TEXT NOT NULL,
    document_id TEXT NOT NULL UNIQUE,
    document_number TEXT NOT NULL,
    created_at TEXT NOT NULL,
    FOREIGN KEY(document_id) REFERENCES custody_documents(id) ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS custody_operation_receipts_created_at_idx
    ON custody_operation_receipts(created_at);
