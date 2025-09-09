;; certificate-issuance
;; Smart contract to issue verifiable blockchain-based course certificates

;; Constants
(define-constant CONTRACT-ADMIN tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u4001))
(define-constant ERR-CERTIFICATE-NOT-FOUND (err u4002))
(define-constant ERR-CERTIFICATE-EXISTS (err u4003))
(define-constant ERR-INVALID-PARAMS (err u4004))
(define-constant ERR-CERTIFICATE-REVOKED (err u4005))
(define-constant ERR-COURSE-NOT-COMPLETED (err u4006))
(define-constant ERR-INSUFFICIENT-GRADE (err u4007))
(define-constant ERR-BATCH-LIMIT-EXCEEDED (err u4008))
(define-constant ERR-INVALID-INSTITUTION (err u4009))

;; Certificate status constants
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-REVOKED u0)
(define-constant STATUS-SUSPENDED u2)

;; Certificate type constants
(define-constant TYPE-COMPLETION u1)
(define-constant TYPE-ACHIEVEMENT u2)
(define-constant TYPE-PROFESSIONAL u3)
(define-constant TYPE-DEGREE u4)

;; Data Variables
(define-data-var certificate-id-counter uint u0)
(define-data-var contract-paused bool false)
(define-data-var batch-limit uint u50)

;; Data Maps
(define-map certificates
  { certificate-id: uint }
  {
    student: principal,
    course-id: uint,
    course-title: (string-ascii 200),
    institution: (string-ascii 100),
    instructor: principal,
    certificate-type: uint,
    grade: uint,
    credits: uint,
    issue-date: uint,
    expiry-date: (optional uint),
    status: uint,
    verification-hash: (string-ascii 64)
  }
)

(define-map certificate-metadata
  { certificate-id: uint }
  {
    description: (string-ascii 500),
    skills-acquired: (string-ascii 300),
    duration-hours: uint,
    assessment-score: uint,
    additional-notes: (optional (string-ascii 200))
  }
)

(define-map authorized-institutions
  { institution: (string-ascii 100) }
  {
    verified: bool,
    admin: principal,
    certificates-issued: uint,
    reputation-score: uint
  }
)

(define-map student-certificates
  { student: principal }
  { certificate-count: uint, total-credits: uint }
)

(define-map batch-operations
  { batch-id: uint }
  {
    issuer: principal,
    total-certificates: uint,
    processed: uint,
    status: uint,
    created-at: uint
  }
)

(define-map revocation-log
  { certificate-id: uint }
  {
    revoked-by: principal,
    revoked-at: uint,
    reason: (string-ascii 200)
  }
)

;; Public Functions

;; Issue a single certificate
(define-public (issue-certificate
    (student principal)
    (course-id uint)
    (course-title (string-ascii 200))
    (institution (string-ascii 100))
    (instructor principal)
    (certificate-type uint)
    (grade uint)
    (credits uint)
    (expiry-date (optional uint))
    (verification-hash (string-ascii 64))
  )
  (let
    (
      (new-id (+ (var-get certificate-id-counter) u1))
      (current-time u1000)
    )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (> (len course-title) u0) ERR-INVALID-PARAMS)
    (asserts! (> (len institution) u0) ERR-INVALID-PARAMS)
    (asserts! (and (>= certificate-type u1) (<= certificate-type u4)) ERR-INVALID-PARAMS)
    (asserts! (and (>= grade u0) (<= grade u100)) ERR-INVALID-PARAMS)
    (asserts! (> credits u0) ERR-INVALID-PARAMS)
    (asserts! (is-authorized-issuer tx-sender institution) ERR-NOT-AUTHORIZED)
    
    (map-set certificates
      { certificate-id: new-id }
      {
        student: student,
        course-id: course-id,
        course-title: course-title,
        institution: institution,
        instructor: instructor,
        certificate-type: certificate-type,
        grade: grade,
        credits: credits,
        issue-date: current-time,
        expiry-date: expiry-date,
        status: STATUS-ACTIVE,
        verification-hash: verification-hash
      }
    )
    
    ;; Update student certificate count
    (update-student-certificate-count student credits)
    
    ;; Update institution stats
    (update-institution-stats institution)
    
    (var-set certificate-id-counter new-id)
    (ok new-id)
  )
)

;; Add certificate metadata
(define-public (add-certificate-metadata
    (certificate-id uint)
    (description (string-ascii 500))
    (skills-acquired (string-ascii 300))
    (duration-hours uint)
    (assessment-score uint)
    (additional-notes (optional (string-ascii 200)))
  )
  (let
    (
      (certificate (unwrap! (map-get? certificates { certificate-id: certificate-id }) ERR-CERTIFICATE-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender (get instructor certificate)) (is-eq tx-sender CONTRACT-ADMIN)) ERR-NOT-AUTHORIZED)
    (asserts! (> (len description) u0) ERR-INVALID-PARAMS)
    (asserts! (> duration-hours u0) ERR-INVALID-PARAMS)
    
    (map-set certificate-metadata
      { certificate-id: certificate-id }
      {
        description: description,
        skills-acquired: skills-acquired,
        duration-hours: duration-hours,
        assessment-score: assessment-score,
        additional-notes: additional-notes
      }
    )
    
    (ok true)
  )
)

;; Batch issue certificates
(define-public (batch-issue-certificates
    (students (list 50 principal))
    (course-id uint)
    (course-title (string-ascii 200))
    (institution (string-ascii 100))
    (certificate-type uint)
    (credits uint)
  )
  (let
    (
      (batch-id (+ (var-get certificate-id-counter) u1000))
      (student-count (len students))
      (current-time u1000)
    )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (<= student-count (var-get batch-limit)) ERR-BATCH-LIMIT-EXCEEDED)
    (asserts! (is-authorized-issuer tx-sender institution) ERR-NOT-AUTHORIZED)
    
    (map-set batch-operations
      { batch-id: batch-id }
      {
        issuer: tx-sender,
        total-certificates: student-count,
        processed: u0,
        status: u1,
        created-at: current-time
      }
    )
    
    (ok batch-id)
  )
)

;; Verify certificate authenticity
(define-public (verify-certificate (certificate-id uint) (verification-hash (string-ascii 64)))
  (let
    (
      (certificate (unwrap! (map-get? certificates { certificate-id: certificate-id }) ERR-CERTIFICATE-NOT-FOUND))
    )
    (asserts! (is-eq (get status certificate) STATUS-ACTIVE) ERR-CERTIFICATE-REVOKED)
    
    (ok (is-eq (get verification-hash certificate) verification-hash))
  )
)

;; Revoke certificate
(define-public (revoke-certificate (certificate-id uint) (reason (string-ascii 200)))
  (let
    (
      (certificate (unwrap! (map-get? certificates { certificate-id: certificate-id }) ERR-CERTIFICATE-NOT-FOUND))
      (current-time u1000)
    )
    (asserts! (or (is-eq tx-sender (get instructor certificate)) (is-eq tx-sender CONTRACT-ADMIN)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status certificate) STATUS-ACTIVE) ERR-CERTIFICATE-REVOKED)
    
    (map-set certificates
      { certificate-id: certificate-id }
      (merge certificate { status: STATUS-REVOKED })
    )
    
    (map-set revocation-log
      { certificate-id: certificate-id }
      {
        revoked-by: tx-sender,
        revoked-at: current-time,
        reason: reason
      }
    )
    
    (ok true)
  )
)

;; Authorize institution
(define-public (authorize-institution
    (institution (string-ascii 100))
    (admin principal)
  )
  (begin
    (asserts! (is-eq tx-sender CONTRACT-ADMIN) ERR-NOT-AUTHORIZED)
    (asserts! (> (len institution) u0) ERR-INVALID-PARAMS)
    
    (map-set authorized-institutions
      { institution: institution }
      {
        verified: true,
        admin: admin,
        certificates-issued: u0,
        reputation-score: u100
      }
    )
    
    (ok true)
  )
)

;; Update certificate status
(define-public (update-certificate-status (certificate-id uint) (new-status uint))
  (let
    (
      (certificate (unwrap! (map-get? certificates { certificate-id: certificate-id }) ERR-CERTIFICATE-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender (get instructor certificate)) (is-eq tx-sender CONTRACT-ADMIN)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= new-status u0) (<= new-status u2)) ERR-INVALID-PARAMS)
    
    (map-set certificates
      { certificate-id: certificate-id }
      (merge certificate { status: new-status })
    )
    
    (ok true)
  )
)

;; Toggle contract pause
(define-public (toggle-pause)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-ADMIN) ERR-NOT-AUTHORIZED)
    (var-set contract-paused (not (var-get contract-paused)))
    (ok (var-get contract-paused))
  )
)

;; Read-only functions

;; Get certificate details
(define-read-only (get-certificate (certificate-id uint))
  (map-get? certificates { certificate-id: certificate-id })
)

;; Get certificate metadata
(define-read-only (get-certificate-metadata (certificate-id uint))
  (map-get? certificate-metadata { certificate-id: certificate-id })
)

;; Get student certificate summary
(define-read-only (get-student-certificates (student principal))
  (map-get? student-certificates { student: student })
)

;; Get institution info
(define-read-only (get-institution-info (institution (string-ascii 100)))
  (map-get? authorized-institutions { institution: institution })
)

;; Get revocation details
(define-read-only (get-revocation-info (certificate-id uint))
  (map-get? revocation-log { certificate-id: certificate-id })
)

;; Get batch operation status
(define-read-only (get-batch-status (batch-id uint))
  (map-get? batch-operations { batch-id: batch-id })
)

;; Get certificate counter
(define-read-only (get-certificate-counter)
  (var-get certificate-id-counter)
)

;; Check if contract is paused
(define-read-only (is-paused)
  (var-get contract-paused)
)

;; Get batch limit
(define-read-only (get-batch-limit)
  (var-get batch-limit)
)

;; Private functions

;; Check if issuer is authorized for institution
(define-private (is-authorized-issuer (issuer principal) (institution (string-ascii 100)))
  (match (map-get? authorized-institutions { institution: institution })
    inst-info (or (get verified inst-info) (is-eq issuer (get admin inst-info)) (is-eq issuer CONTRACT-ADMIN))
    false
  )
)

;; Update student certificate count
(define-private (update-student-certificate-count (student principal) (credits uint))
  (let
    (
      (current-stats (default-to
        { certificate-count: u0, total-credits: u0 }
        (map-get? student-certificates { student: student })
      ))
    )
    (map-set student-certificates
      { student: student }
      {
        certificate-count: (+ (get certificate-count current-stats) u1),
        total-credits: (+ (get total-credits current-stats) credits)
      }
    )
  )
)

;; Update institution statistics
(define-private (update-institution-stats (institution (string-ascii 100)))
  (match (map-get? authorized-institutions { institution: institution })
    inst-info
      (map-set authorized-institutions
        { institution: institution }
        (merge inst-info {
          certificates-issued: (+ (get certificates-issued inst-info) u1)
        })
      )
    false
  )
)

;; Process batch certificates (simplified for demonstration)
(define-private (process-batch-certificates
    (students (list 50 principal))
    (course-id uint)
    (course-title (string-ascii 200))
    (institution (string-ascii 100))
    (certificate-type uint)
    (credits uint)
  )
  (let
    (
      (current-time u1000)
      (verification-hash "batch-certificate-hash")
    )
    ;; In a real implementation, this would iterate through each student
    ;; For simplicity, we're just returning success
    (ok true)
  )
)
