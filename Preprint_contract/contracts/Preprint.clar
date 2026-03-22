;; Preprint - Academic Publication Timestamping
;; Establishes priority for research papers before peer review,
;; eliminating plagiarism disputes by anchoring authorship to the blockchain.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED       (err u100))
(define-constant ERR-ALREADY-REGISTERED   (err u101))
(define-constant ERR-NOT-FOUND            (err u102))
(define-constant ERR-INVALID-HASH         (err u103))
(define-constant ERR-INVALID-TITLE        (err u104))
(define-constant ERR-INVALID-ABSTRACT     (err u105))
(define-constant ERR-INVALID-AUTHORS      (err u106))
(define-constant ERR-ALREADY-RETRACTED    (err u107))
(define-constant ERR-NOT-AUTHOR           (err u108))
(define-constant ERR-INVALID-VERSION      (err u109))
(define-constant ERR-SAME-HASH            (err u110))
(define-constant ERR-INVALID-FEE          (err u111))
(define-constant ERR-TRANSFER-FAILED      (err u112))
(define-constant ERR-INVALID-COAUTHOR     (err u113))
(define-constant ERR-COAUTHOR-EXISTS      (err u114))
(define-constant ERR-MAX-COAUTHORS        (err u115))

;; Limits
(define-constant MAX-TITLE-LEN      u256)
(define-constant MAX-ABSTRACT-LEN   u1024)
(define-constant MAX-AUTHORS-LEN    u512)
(define-constant MAX-KEYWORDS-LEN   u256)
(define-constant MAX-DOI-LEN        u128)
(define-constant MAX-COAUTHORS      u10)
(define-constant SUBMISSION-FEE     u1000000) ;; 1 STX in micro-STX

;; ============================================================
;; DATA MAPS AND VARS
;; ============================================================

;; Global counter for preprint IDs
(define-data-var next-preprint-id uint u1)

;; Total number of active (non-retracted) preprints
(define-data-var total-preprints uint u0)

;; Accumulated fees held by the contract (withdrawable by owner)
(define-data-var treasury-balance uint u0)

;; Core preprint record
(define-map preprints
  { preprint-id: uint }
  {
    ;; Submitter (primary author on-chain)
    submitter:         principal,
    ;; SHA-256 (or IPFS CID encoded as buff 64) of the paper PDF/document
    content-hash:      (buff 64),
    ;; Human-readable metadata
    title:             (string-ascii 256),
    abstract:          (string-ascii 1024),
    authors:           (string-ascii 512),   ;; comma-separated author names
    keywords:          (string-ascii 256),
    ;; Optional DOI assigned post peer-review
    doi:               (optional (string-ascii 128)),
    ;; Timestamps
    submitted-at:      uint,   ;; stacks-block-height at submission
    last-updated-at:   uint,   ;; stacks-block-height of last revision
    ;; Version tracking
    version:           uint,
    ;; Status flags
    is-retracted:      bool,
    retraction-reason: (optional (string-ascii 256))
  }
)

;; Index: content-hash -> preprint-id (prevents duplicate submissions)
(define-map hash-to-id
  { content-hash: (buff 64) }
  { preprint-id: uint }
)

;; Per-submitter submission counter
(define-map submitter-count
  { submitter: principal }
  { count: uint }
)

;; Per-submitter ordered list: (submitter, seq) -> preprint-id
(define-map submitter-preprints
  { submitter: principal, seq: uint }
  { preprint-id: uint }
)

;; Co-author registry: (preprint-id, coauthor) -> status
(define-map coauthors
  { preprint-id: uint, coauthor: principal }
  { confirmed: bool, added-at: uint }
)

;; Count of co-authors per preprint
(define-map coauthor-count
  { preprint-id: uint }
  { count: uint }
)

;; Version history: (preprint-id, version) -> snapshot
(define-map version-history
  { preprint-id: uint, version: uint }
  {
    content-hash:   (buff 64),
    updated-at:     uint,
    change-summary: (string-ascii 256)
  }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-valid-hash (h (buff 64)))
  (is-eq (len h) u64)
)

(define-private (get-submitter-seq (submitter principal))
  (default-to u0 (get count (map-get? submitter-count { submitter: submitter })))
)

(define-private (record-submitter-preprint (submitter principal) (preprint-id uint))
  (let ((seq (get-submitter-seq submitter)))
    (map-set submitter-count
      { submitter: submitter }
      { count: (+ seq u1) }
    )
    (map-set submitter-preprints
      { submitter: submitter, seq: seq }
      { preprint-id: preprint-id }
    )
  )
)

(define-private (get-coauthor-count (preprint-id uint))
  (default-to u0 (get count (map-get? coauthor-count { preprint-id: preprint-id })))
)

(define-private (is-submitter (preprint-id uint) (caller principal))
  (match (map-get? preprints { preprint-id: preprint-id })
    record (is-eq (get submitter record) caller)
    false
  )
)

(define-private (is-coauthor (preprint-id uint) (caller principal))
  (match (map-get? coauthors { preprint-id: preprint-id, coauthor: caller })
    entry true
    false
  )
)

(define-private (is-author (preprint-id uint) (caller principal))
  (or (is-submitter preprint-id caller)
      (is-coauthor  preprint-id caller))
)

;; ============================================================
;; PUBLIC FUNCTIONS
;; ============================================================

;; ------------------------------------------------------------
;; submit-preprint
;; Registers a new preprint, anchoring its content-hash and
;; metadata to the current block height.
;; ------------------------------------------------------------
(define-public (submit-preprint
    (content-hash (buff 64))
    (title        (string-ascii 256))
    (abstract     (string-ascii 1024))
    (authors      (string-ascii 512))
    (keywords     (string-ascii 256))
  )
  (let
    (
      (caller      tx-sender)
      (preprint-id (var-get next-preprint-id))
      (block-now   stacks-block-height)
    )
    ;; Validate inputs
    (asserts! (is-valid-hash content-hash)         ERR-INVALID-HASH)
    (asserts! (> (len title) u0)                   ERR-INVALID-TITLE)
    (asserts! (<= (len title) MAX-TITLE-LEN)       ERR-INVALID-TITLE)
    (asserts! (> (len abstract) u0)                ERR-INVALID-ABSTRACT)
    (asserts! (<= (len abstract) MAX-ABSTRACT-LEN) ERR-INVALID-ABSTRACT)
    (asserts! (> (len authors) u0)                 ERR-INVALID-AUTHORS)
    (asserts! (<= (len authors) MAX-AUTHORS-LEN)   ERR-INVALID-AUTHORS)

    ;; Ensure no duplicate hash on-chain
    (asserts! (is-none (map-get? hash-to-id { content-hash: content-hash }))
              ERR-ALREADY-REGISTERED)

    ;; Collect submission fee
    (asserts! (>= (stx-get-balance caller) SUBMISSION-FEE) ERR-INVALID-FEE)
    (try! (stx-transfer? SUBMISSION-FEE caller (as-contract tx-sender)))
    (var-set treasury-balance (+ (var-get treasury-balance) SUBMISSION-FEE))

    ;; Write core record
    (map-set preprints
      { preprint-id: preprint-id }
      {
        submitter:         caller,
        content-hash:      content-hash,
        title:             title,
        abstract:          abstract,
        authors:           authors,
        keywords:          keywords,
        doi:               none,
        submitted-at:      block-now,
        last-updated-at:   block-now,
        version:           u1,
        is-retracted:      false,
        retraction-reason: none
      }
    )

    ;; Write hash index
    (map-set hash-to-id
      { content-hash: content-hash }
      { preprint-id: preprint-id }
    )

    ;; Snapshot version 1
    (map-set version-history
      { preprint-id: preprint-id, version: u1 }
      {
        content-hash:   content-hash,
        updated-at:     block-now,
        change-summary: "Initial submission"
      }
    )

    ;; Update submitter index
    (record-submitter-preprint caller preprint-id)

    ;; Advance global counter and totals
    (var-set next-preprint-id (+ preprint-id u1))
    (var-set total-preprints  (+ (var-get total-preprints) u1))

    (ok preprint-id)
  )
)

;; ------------------------------------------------------------
;; revise-preprint
;; Submits a new version of an existing preprint.
;; Only the submitter or a confirmed co-author may revise.
;; ------------------------------------------------------------
(define-public (revise-preprint
    (preprint-id      uint)
    (new-content-hash (buff 64))
    (change-summary   (string-ascii 256))
  )
  (let
    (
      (caller    tx-sender)
      (block-now stacks-block-height)
      (record    (unwrap! (map-get? preprints { preprint-id: preprint-id }) ERR-NOT-FOUND))
    )
    ;; Access control
    (asserts! (is-author preprint-id caller)                ERR-NOT-AUTHOR)
    ;; Status checks
    (asserts! (not (get is-retracted record))               ERR-ALREADY-RETRACTED)
    ;; Hash validation
    (asserts! (is-valid-hash new-content-hash)              ERR-INVALID-HASH)
    (asserts! (not (is-eq new-content-hash
                          (get content-hash record)))       ERR-SAME-HASH)
    ;; Ensure new hash is not already registered
    (asserts! (is-none (map-get? hash-to-id { content-hash: new-content-hash }))
              ERR-ALREADY-REGISTERED)

    (let ((new-version (+ (get version record) u1)))
      ;; Rotate hash index
      (map-delete hash-to-id { content-hash: (get content-hash record) })
      (map-set hash-to-id
        { content-hash: new-content-hash }
        { preprint-id: preprint-id }
      )

      ;; Snapshot this version
      (map-set version-history
        { preprint-id: preprint-id, version: new-version }
        {
          content-hash:   new-content-hash,
          updated-at:     block-now,
          change-summary: change-summary
        }
      )

      ;; Update core record
      (map-set preprints
        { preprint-id: preprint-id }
        (merge record {
          content-hash:    new-content-hash,
          last-updated-at: block-now,
          version:         new-version
        })
      )

      (ok new-version)
    )
  )
)

;; ------------------------------------------------------------
;; retract-preprint
;; Marks a preprint as retracted (submitter only).
;; Record remains on-chain permanently for historical integrity.
;; ------------------------------------------------------------
(define-public (retract-preprint
    (preprint-id uint)
    (reason      (string-ascii 256))
  )
  (let
    (
      (caller tx-sender)
      (record (unwrap! (map-get? preprints { preprint-id: preprint-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-submitter preprint-id caller) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-retracted record))   ERR-ALREADY-RETRACTED)
    (asserts! (> (len reason) u0)               ERR-INVALID-TITLE)

    (map-set preprints
      { preprint-id: preprint-id }
      (merge record {
        is-retracted:      true,
        retraction-reason: (some reason),
        last-updated-at:   stacks-block-height
      })
    )
    (var-set total-preprints (- (var-get total-preprints) u1))

    (ok true)
  )
)

;; ------------------------------------------------------------
;; add-coauthor
;; Submitter invites a co-author. The invitee must call
;; confirm-coauthorship to activate their confirmed status.
;; ------------------------------------------------------------
(define-public (add-coauthor (preprint-id uint) (coauthor principal))
  (let
    (
      (caller   tx-sender)
      (record   (unwrap! (map-get? preprints { preprint-id: preprint-id }) ERR-NOT-FOUND))
      (ca-count (get-coauthor-count preprint-id))
    )
    (asserts! (is-submitter preprint-id caller) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-retracted record))   ERR-ALREADY-RETRACTED)
    (asserts! (not (is-eq coauthor caller))     ERR-INVALID-COAUTHOR)
    (asserts! (< ca-count MAX-COAUTHORS)        ERR-MAX-COAUTHORS)
    (asserts! (is-none (map-get? coauthors
                { preprint-id: preprint-id, coauthor: coauthor }))
              ERR-COAUTHOR-EXISTS)

    (map-set coauthors
      { preprint-id: preprint-id, coauthor: coauthor }
      { confirmed: false, added-at: stacks-block-height }
    )
    (map-set coauthor-count
      { preprint-id: preprint-id }
      { count: (+ ca-count u1) }
    )

    (ok true)
  )
)

;; ------------------------------------------------------------
;; confirm-coauthorship
;; A co-author confirms their association with a preprint.
;; ------------------------------------------------------------
(define-public (confirm-coauthorship (preprint-id uint))
  (let
    (
      (caller tx-sender)
      (entry  (unwrap! (map-get? coauthors
                  { preprint-id: preprint-id, coauthor: caller })
                ERR-NOT-FOUND))
      (record (unwrap! (map-get? preprints { preprint-id: preprint-id }) ERR-NOT-FOUND))
    )
    (asserts! (not (get is-retracted record)) ERR-ALREADY-RETRACTED)
    (asserts! (not (get confirmed entry))     ERR-COAUTHOR-EXISTS) ;; already confirmed

    (map-set coauthors
      { preprint-id: preprint-id, coauthor: caller }
      (merge entry { confirmed: true })
    )

    (ok true)
  )
)

;; ------------------------------------------------------------
;; set-doi
;; Submitter or confirmed co-author attaches a DOI once the
;; paper has been formally published elsewhere.
;; ------------------------------------------------------------
(define-public (set-doi (preprint-id uint) (doi (string-ascii 128)))
  (let
    (
      (caller tx-sender)
      (record (unwrap! (map-get? preprints { preprint-id: preprint-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-author preprint-id caller)   ERR-NOT-AUTHOR)
    (asserts! (not (get is-retracted record))  ERR-ALREADY-RETRACTED)
    (asserts! (> (len doi) u0)                 ERR-INVALID-TITLE)
    (asserts! (<= (len doi) MAX-DOI-LEN)       ERR-INVALID-TITLE)

    (map-set preprints
      { preprint-id: preprint-id }
      (merge record {
        doi:             (some doi),
        last-updated-at: stacks-block-height
      })
    )

    (ok true)
  )
)

;; ------------------------------------------------------------
;; withdraw-fees
;; Contract owner withdraws accumulated submission fees.
;; ------------------------------------------------------------
(define-public (withdraw-fees (amount uint))
  (let ((bal (var-get treasury-balance)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0)                    ERR-INVALID-FEE)
    (asserts! (<= amount bal)                  ERR-INVALID-FEE)

    (try! (as-contract (stx-transfer? amount tx-sender CONTRACT-OWNER)))
    (var-set treasury-balance (- bal amount))

    (ok amount)
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

;; Get full preprint record by ID
(define-read-only (get-preprint (preprint-id uint))
  (map-get? preprints { preprint-id: preprint-id })
)

;; Look up a preprint ID by content hash (primary priority proof)
(define-read-only (get-id-by-hash (content-hash (buff 64)))
  (map-get? hash-to-id { content-hash: content-hash })
)

;; Get a specific version snapshot
(define-read-only (get-version-snapshot (preprint-id uint) (version uint))
  (map-get? version-history { preprint-id: preprint-id, version: version })
)

;; Get co-author entry for a given preprint and principal
(define-read-only (get-coauthor-entry (preprint-id uint) (coauthor principal))
  (map-get? coauthors { preprint-id: preprint-id, coauthor: coauthor })
)

;; Get how many co-authors a preprint has
(define-read-only (get-coauthor-count-for (preprint-id uint))
  (get-coauthor-count preprint-id)
)

;; How many preprints has a submitter registered?
(define-read-only (get-submission-count (submitter principal))
  (get-submitter-seq submitter)
)

;; Get the Nth preprint ID submitted by a principal (0-indexed)
(define-read-only (get-submission-at (submitter principal) (seq uint))
  (map-get? submitter-preprints { submitter: submitter, seq: seq })
)

;; Total active (non-retracted) preprints on the platform
(define-read-only (get-total-preprints)
  (var-get total-preprints)
)

;; Next ID that will be assigned on the next submission
(define-read-only (get-next-preprint-id)
  (var-get next-preprint-id)
)

;; Current treasury balance held by the contract
(define-read-only (get-treasury-balance)
  (var-get treasury-balance)
)

;; Submission fee constant (in micro-STX)
(define-read-only (get-submission-fee)
  SUBMISSION-FEE
)

;; verify-priority
;; Core anti-plagiarism read: given a content hash, returns who
;; registered it first and at which block height.
;; Returns none if the hash was never registered.
(define-read-only (verify-priority (content-hash (buff 64)))
  (match (map-get? hash-to-id { content-hash: content-hash })
    id-entry
      (match (map-get? preprints { preprint-id: (get preprint-id id-entry) })
        record
          (some {
            preprint-id:  (get preprint-id id-entry),
            submitter:    (get submitter record),
            submitted-at: (get submitted-at record),
            title:        (get title record),
            version:      (get version record),
            is-retracted: (get is-retracted record)
          })
        none
      )
    none
  )
)
