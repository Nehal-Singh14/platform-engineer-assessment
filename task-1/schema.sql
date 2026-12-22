-- PostgreSQL schema and query examples for Task 1.
-- Run in a non-production test database first.

CREATE TABLE IF NOT EXISTS applications (
    id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    student_id   BIGINT NOT NULL,
    job_id       BIGINT NOT NULL,
    status       VARCHAR(20) NOT NULL DEFAULT 'SUBMITTED',
    submitted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT applications_status_check
        CHECK (status IN ('SUBMITTED', 'UNDER_REVIEW', 'SHORTLISTED',
                          'REJECTED', 'WITHDRAWN')),

    -- Final idempotency guard for concurrent retries / duplicate SQS deliveries.
    CONSTRAINT applications_student_job_unique
        UNIQUE (student_id, job_id)
);

-- Supports: latest 20 applications for one job.
CREATE INDEX IF NOT EXISTS idx_applications_job_latest
    ON applications (job_id, submitted_at DESC, id DESC)
    INCLUDE (student_id, status);

-- Idempotent insert:
-- If the same student retries the same job application, the unique constraint
-- prevents a duplicate row. The caller should return the existing application
-- or its status rather than creating a second row.
INSERT INTO applications (student_id, job_id, status)
VALUES (10001, 501, 'SUBMITTED')
ON CONFLICT (student_id, job_id) DO NOTHING;

-- Latest 20 applications for a given job.
-- Replace :job_id with a bound parameter in the application (never string-concatenate).
SELECT id, student_id, job_id, status, submitted_at
FROM applications
WHERE job_id = :job_id
ORDER BY submitted_at DESC, id DESC
LIMIT 20;

-- Optional lookup after a duplicate insert, to return the existing record.
SELECT id, status, submitted_at
FROM applications
WHERE student_id = :student_id
  AND job_id = :job_id;

-- Restore-test outline (execute in a disposable test environment):
-- 1. Take an automated RDS snapshot / confirm point-in-time recovery is enabled.
-- 2. Restore the snapshot to a new temporary DB instance (do not overwrite production).
-- 3. Run schema checks and compare row counts / selected checksums for a safe sample.
-- 4. Verify application reads and writes against the restored instance.
-- 5. Record restore duration (RTO) and data-loss window (RPO), then delete the test DB.
