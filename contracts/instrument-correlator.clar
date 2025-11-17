;; Instrument Correlator Contract
;; Quality assurance platform for comparing analyzer results and verifying method consistency

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-invalid-study (err u102))
(define-constant err-not-found (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-invalid-status (err u105))
(define-constant err-insufficient-data (err u106))
(define-constant err-invalid-measurement (err u107))

;; Study status types
(define-constant status-active u1)
(define-constant status-completed u2)
(define-constant status-cancelled u3)

;; Minimum pairs required for correlation calculation
(define-constant min-pairs-required u10)

;; Data Variables
(define-data-var study-counter uint u0)
(define-data-var measurement-counter uint u0)

;; Data Maps
(define-map authorized-personnel principal bool)

(define-map correlation-studies
  uint
  {
    initiator: principal,
    instrument-a-name: (string-ascii 100),
    instrument-b-name: (string-ascii 100),
    specimen-type: (string-ascii 100),
    start-timestamp: uint,
    completion-timestamp: (optional uint),
    status: uint,
    measurement-count: uint,
    notes: (string-utf8 500)
  }
)

(define-map measurement-pairs
  uint
  {
    study-id: uint,
    sample-id: (string-ascii 50),
    instrument-a-result: uint,
    instrument-b-result: uint,
    measurement-timestamp: uint,
    recorded-by: principal
  }
)

(define-map study-results
  uint
  {
    total-pairs: uint,
    sum-a: uint,
    sum-b: uint,
    mean-a: uint,
    mean-b: uint,
    correlation-valid: bool,
    approved: bool,
    approved-by: (optional principal),
    approval-timestamp: (optional uint)
  }
)

(define-map personnel-stats
  principal
  {
    total-studies: uint,
    total-measurements: uint,
    registration-timestamp: uint
  }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-authorized-personnel (personnel principal))
  (default-to false (map-get? authorized-personnel personnel))
)

(define-private (is-valid-status (status uint))
  (or (is-eq status status-active)
      (or (is-eq status status-completed)
          (is-eq status status-cancelled)))
)

;; Public Functions

;; Register authorized laboratory personnel
(define-public (register-personnel (personnel principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (is-none (map-get? personnel-stats personnel)) err-already-exists)
    (map-set authorized-personnel personnel true)
    (map-set personnel-stats personnel {
      total-studies: u0,
      total-measurements: u0,
      registration-timestamp: block-height
    })
    (ok true)
  )
)

;; Revoke personnel authorization
(define-public (revoke-personnel (personnel principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (map-delete authorized-personnel personnel)
    (ok true)
  )
)

;; Create new correlation study
(define-public (create-correlation-study
  (instrument-a-name (string-ascii 100))
  (instrument-b-name (string-ascii 100))
  (specimen-type (string-ascii 100))
  (notes (string-utf8 500))
)
  (let
    (
      (study-id (+ (var-get study-counter) u1))
      (personnel tx-sender)
    )
    (asserts! (is-authorized-personnel personnel) err-not-authorized)
    
    (map-set correlation-studies study-id {
      initiator: personnel,
      instrument-a-name: instrument-a-name,
      instrument-b-name: instrument-b-name,
      specimen-type: specimen-type,
      start-timestamp: block-height,
      completion-timestamp: none,
      status: status-active,
      measurement-count: u0,
      notes: notes
    })
    
    ;; Initialize study results
    (map-set study-results study-id {
      total-pairs: u0,
      sum-a: u0,
      sum-b: u0,
      mean-a: u0,
      mean-b: u0,
      correlation-valid: false,
      approved: false,
      approved-by: none,
      approval-timestamp: none
    })
    
    ;; Update personnel statistics
    (match (map-get? personnel-stats personnel)
      stats (map-set personnel-stats personnel {
        total-studies: (+ (get total-studies stats) u1),
        total-measurements: (get total-measurements stats),
        registration-timestamp: (get registration-timestamp stats)
      })
      false
    )
    
    (var-set study-counter study-id)
    (ok study-id)
  )
)

;; Add measurement pair to correlation study
(define-public (add-measurement-pair
  (study-id uint)
  (sample-id (string-ascii 50))
  (instrument-a-result uint)
  (instrument-b-result uint)
)
  (let
    (
      (measurement-id (+ (var-get measurement-counter) u1))
      (personnel tx-sender)
    )
    (asserts! (is-authorized-personnel personnel) err-not-authorized)
    (asserts! (> instrument-a-result u0) err-invalid-measurement)
    (asserts! (> instrument-b-result u0) err-invalid-measurement)
    
    (match (map-get? correlation-studies study-id)
      study
        (begin
          (asserts! (is-eq (get status study) status-active) err-invalid-status)
          
          ;; Record measurement pair
          (map-set measurement-pairs measurement-id {
            study-id: study-id,
            sample-id: sample-id,
            instrument-a-result: instrument-a-result,
            instrument-b-result: instrument-b-result,
            measurement-timestamp: block-height,
            recorded-by: personnel
          })
          
          ;; Update study measurement count
          (map-set correlation-studies study-id
            (merge study { measurement-count: (+ (get measurement-count study) u1) })
          )
          
          ;; Update study results running totals
          (match (map-get? study-results study-id)
            results
              (map-set study-results study-id {
                total-pairs: (+ (get total-pairs results) u1),
                sum-a: (+ (get sum-a results) instrument-a-result),
                sum-b: (+ (get sum-b results) instrument-b-result),
                mean-a: (/ (+ (get sum-a results) instrument-a-result) (+ (get total-pairs results) u1)),
                mean-b: (/ (+ (get sum-b results) instrument-b-result) (+ (get total-pairs results) u1)),
                correlation-valid: (>= (+ (get total-pairs results) u1) min-pairs-required),
                approved: (get approved results),
                approved-by: (get approved-by results),
                approval-timestamp: (get approval-timestamp results)
              })
            false
          )
          
          ;; Update personnel statistics
          (match (map-get? personnel-stats personnel)
            stats (map-set personnel-stats personnel {
              total-studies: (get total-studies stats),
              total-measurements: (+ (get total-measurements stats) u1),
              registration-timestamp: (get registration-timestamp stats)
            })
            false
          )
          
          (var-set measurement-counter measurement-id)
          (ok measurement-id)
        )
      err-not-found
    )
  )
)

;; Complete correlation study
(define-public (complete-study (study-id uint))
  (let
    (
      (personnel tx-sender)
    )
    (asserts! (is-authorized-personnel personnel) err-not-authorized)
    
    (match (map-get? correlation-studies study-id)
      study
        (begin
          (asserts! (is-eq (get initiator study) personnel) err-not-authorized)
          (asserts! (is-eq (get status study) status-active) err-invalid-status)
          (asserts! (>= (get measurement-count study) min-pairs-required) err-insufficient-data)
          
          (map-set correlation-studies study-id
            (merge study {
              status: status-completed,
              completion-timestamp: (some block-height)
            })
          )
          (ok true)
        )
      err-not-found
    )
  )
)

;; Cancel correlation study
(define-public (cancel-study (study-id uint))
  (let
    (
      (personnel tx-sender)
    )
    (asserts! (is-authorized-personnel personnel) err-not-authorized)
    
    (match (map-get? correlation-studies study-id)
      study
        (begin
          (asserts! (is-eq (get initiator study) personnel) err-not-authorized)
          (asserts! (is-eq (get status study) status-active) err-invalid-status)
          
          (map-set correlation-studies study-id
            (merge study { status: status-cancelled })
          )
          (ok true)
        )
      err-not-found
    )
  )
)

;; Approve study results (owner only)
(define-public (approve-study (study-id uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    
    (match (map-get? study-results study-id)
      results
        (begin
          (asserts! (get correlation-valid results) err-insufficient-data)
          
          (map-set study-results study-id
            (merge results {
              approved: true,
              approved-by: (some tx-sender),
              approval-timestamp: (some block-height)
            })
          )
          (ok true)
        )
      err-not-found
    )
  )
)

;; Read-only Functions

(define-read-only (get-study (study-id uint))
  (map-get? correlation-studies study-id)
)

(define-read-only (get-measurement-pair (measurement-id uint))
  (map-get? measurement-pairs measurement-id)
)

(define-read-only (get-study-results (study-id uint))
  (map-get? study-results study-id)
)

(define-read-only (get-personnel-stats (personnel principal))
  (map-get? personnel-stats personnel)
)

(define-read-only (is-personnel-authorized (personnel principal))
  (is-authorized-personnel personnel)
)

(define-read-only (get-study-count)
  (var-get study-counter)
)

(define-read-only (get-measurement-count)
  (var-get measurement-counter)
)

(define-read-only (get-contract-owner)
  contract-owner
)


;; title: instrument-correlator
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

