;; Credential Issuer
;; Blockchain-based academic credential issuance and verification system

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-credential-not-found (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-institution-not-registered (err u104))
(define-constant err-already-revoked (err u105))
(define-constant err-invalid-data (err u106))
(define-constant err-institution-inactive (err u107))

;; Data Variables
(define-data-var credential-counter uint u0)
(define-data-var institution-counter uint u0)
(define-data-var total-verifications uint u0)

;; Data Maps
(define-map credentials
  uint
  {
    institution: principal,
    student-id: (string-ascii 100),
    credential-type: (string-ascii 50),
    field-of-study: (string-ascii 100),
    issuance-date: uint,
    credential-hash: (buff 32),
    revoked: bool,
    revocation-reason: (optional (string-utf8 200))
  }
)

(define-map institutions
  principal
  {
    name: (string-ascii 100),
    registration-date: uint,
    active: bool,
    credentials-issued: uint
  }
)

(define-map student-credentials
  (string-ascii 100)
  (list 50 uint)
)

(define-map institution-credentials
  principal
  (list 200 uint)
)

(define-map verification-log
  { credential-id: uint, verifier: principal }
  { verification-date: uint, verified: bool }
)

;; Read-only functions

(define-read-only (get-credential (credential-id uint))
  (map-get? credentials credential-id)
)

(define-read-only (get-institution (institution principal))
  (map-get? institutions institution)
)

(define-read-only (get-credential-count)
  (ok (var-get credential-counter))
)

(define-read-only (get-institution-count)
  (ok (var-get institution-counter))
)

(define-read-only (get-total-verifications)
  (ok (var-get total-verifications))
)

(define-read-only (get-student-credentials (student-id (string-ascii 100)))
  (default-to (list) (map-get? student-credentials student-id))
)

(define-read-only (get-institution-credentials (institution principal))
  (default-to (list) (map-get? institution-credentials institution))
)

(define-read-only (verify-credential (credential-id uint))
  (match (map-get? credentials credential-id)
    credential
      (ok {
        valid: (not (get revoked credential)),
        institution: (get institution credential),
        credential-type: (get credential-type credential),
        issuance-date: (get issuance-date credential),
        revoked: (get revoked credential)
      })
    err-credential-not-found
  )
)

(define-read-only (is-institution-active (institution principal))
  (match (map-get? institutions institution)
    inst
      (get active inst)
    false
  )
)

(define-read-only (get-verification-record (credential-id uint) (verifier principal))
  (map-get? verification-log { credential-id: credential-id, verifier: verifier })
)

;; Public functions

(define-public (register-institution (institution principal) (name (string-ascii 100)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? institutions institution)) err-already-exists)
    (map-set institutions institution {
      name: name,
      registration-date: stacks-block-height,
      active: true,
      credentials-issued: u0
    })
    (var-set institution-counter (+ (var-get institution-counter) u1))
    (ok true)
  )
)

(define-public (deactivate-institution (institution principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? institutions institution)
      inst
        (begin
          (map-set institutions institution (merge inst { active: false }))
          (ok true)
        )
      err-institution-not-registered
    )
  )
)

(define-public (activate-institution (institution principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? institutions institution)
      inst
        (begin
          (map-set institutions institution (merge inst { active: true }))
          (ok true)
        )
      err-institution-not-registered
    )
  )
)

(define-public (issue-credential
    (student-id (string-ascii 100))
    (credential-type (string-ascii 50))
    (field-of-study (string-ascii 100))
    (credential-hash (buff 32))
  )
  (let
    (
      (credential-id (+ (var-get credential-counter) u1))
      (institution-data (unwrap! (map-get? institutions tx-sender) err-institution-not-registered))
      (student-creds (get-student-credentials student-id))
      (inst-creds (get-institution-credentials tx-sender))
    )
    (asserts! (get active institution-data) err-institution-inactive)
    (asserts! (> (len student-id) u0) err-invalid-data)
    (asserts! (> (len credential-type) u0) err-invalid-data)
    
    ;; Create credential
    (map-set credentials credential-id {
      institution: tx-sender,
      student-id: student-id,
      credential-type: credential-type,
      field-of-study: field-of-study,
      issuance-date: stacks-block-height,
      credential-hash: credential-hash,
      revoked: false,
      revocation-reason: none
    })
    
    ;; Update student credentials list
    (map-set student-credentials student-id
      (unwrap-panic (as-max-len? (append student-creds credential-id) u50))
    )
    
    ;; Update institution credentials list
    (map-set institution-credentials tx-sender
      (unwrap-panic (as-max-len? (append inst-creds credential-id) u200))
    )
    
    ;; Update institution stats
    (map-set institutions tx-sender
      (merge institution-data { credentials-issued: (+ (get credentials-issued institution-data) u1) })
    )
    
    (var-set credential-counter credential-id)
    (ok credential-id)
  )
)

(define-public (revoke-credential (credential-id uint) (reason (string-utf8 200)))
  (let
    (
      (credential (unwrap! (map-get? credentials credential-id) err-credential-not-found))
    )
    (asserts! (is-eq (get institution credential) tx-sender) err-not-authorized)
    (asserts! (not (get revoked credential)) err-already-revoked)
    (map-set credentials credential-id
      (merge credential { 
        revoked: true,
        revocation-reason: (some reason)
      })
    )
    (ok true)
  )
)

(define-public (verify-and-log (credential-id uint))
  (let
    (
      (credential (unwrap! (map-get? credentials credential-id) err-credential-not-found))
    )
    (map-set verification-log
      { credential-id: credential-id, verifier: tx-sender }
      { verification-date: stacks-block-height, verified: true }
    )
    (var-set total-verifications (+ (var-get total-verifications) u1))
    (ok (not (get revoked credential)))
  )
)

(define-public (batch-issue-credentials
    (student-id (string-ascii 100))
    (credential-type (string-ascii 50))
    (field-of-study (string-ascii 100))
    (credential-hash (buff 32))
    (count uint)
  )
  (begin
    (asserts! (<= count u10) err-invalid-data)
    (asserts! (is-institution-active tx-sender) err-institution-not-registered)
    (issue-credential student-id credential-type field-of-study credential-hash)
  )
)

(define-public (update-institution-name (new-name (string-ascii 100)))
  (match (map-get? institutions tx-sender)
    inst
      (begin
        (map-set institutions tx-sender (merge inst { name: new-name }))
        (ok true)
      )
    err-institution-not-registered
  )
)

;; title: credential-issuer
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

