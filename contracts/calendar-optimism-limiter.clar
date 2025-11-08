;; calendar-optimism-limiter
;; Caps meetings at 55 minutes of 60-minute vibes
;; Manages meeting time allocation and enforces realistic time boundaries

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-duration (err u102))
(define-constant err-meeting-ended (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-already-started (err u105))

;; Maximum meeting duration in minutes
(define-constant max-meeting-duration u55)

;; Data Variables
(define-data-var meeting-nonce uint u0)

;; Meeting status types: scheduled, active, ended, cancelled
(define-map meetings
  { meeting-id: uint }
  {
    title: (string-ascii 100),
    duration: uint,
    start-time: uint,
    end-time: uint,
    actual-end-time: uint,
    overtime-minutes: uint,
    status: (string-ascii 20),
    organizer: principal,
    created-at: uint
  }
)

;; Meeting participants tracking
(define-map meeting-participants
  { meeting-id: uint, participant: principal }
  { joined-at: uint, active: bool }
)

;; Overtime penalty tracking
(define-map overtime-penalties
  { organizer: principal }
  { total-overtime: uint, penalty-count: uint }
)

;; Meeting statistics per organizer
(define-map organizer-stats
  { organizer: principal }
  { 
    total-meetings: uint,
    on-time-meetings: uint,
    total-overtime: uint
  }
)

;; Private Functions

(define-private (is-valid-duration (duration uint))
  (and (> duration u0) (<= duration max-meeting-duration))
)

(define-private (calculate-overtime (scheduled-end uint) (actual-end uint))
  (if (> actual-end scheduled-end)
    (- actual-end scheduled-end)
    u0
  )
)

(define-private (update-organizer-stats (organizer principal) (overtime uint))
  (let (
    (current-stats (default-to 
      { total-meetings: u0, on-time-meetings: u0, total-overtime: u0 }
      (map-get? organizer-stats { organizer: organizer })
    ))
  )
    (map-set organizer-stats
      { organizer: organizer }
      {
        total-meetings: (+ (get total-meetings current-stats) u1),
        on-time-meetings: (if (is-eq overtime u0) 
          (+ (get on-time-meetings current-stats) u1)
          (get on-time-meetings current-stats)
        ),
        total-overtime: (+ (get total-overtime current-stats) overtime)
      }
    )
  )
)

;; Public Functions

;; Create a new meeting with time constraints
(define-public (create-meeting (duration uint) (title (string-ascii 100)))
  (let (
    (meeting-id (+ (var-get meeting-nonce) u1))
    (current-time stacks-block-height)
  )
    (asserts! (is-valid-duration duration) err-invalid-duration)
    
    (map-set meetings
      { meeting-id: meeting-id }
      {
        title: title,
        duration: duration,
        start-time: u0,
        end-time: u0,
        actual-end-time: u0,
        overtime-minutes: u0,
        status: "scheduled",
        organizer: tx-sender,
        created-at: current-time
      }
    )
    
    (var-set meeting-nonce meeting-id)
    (ok meeting-id)
  )
)

;; Start a meeting
(define-public (start-meeting (meeting-id uint))
  (let (
    (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
    (current-time stacks-block-height)
  )
    (asserts! (is-eq (get organizer meeting) tx-sender) err-owner-only)
    (asserts! (is-eq (get status meeting) "scheduled") err-already-started)
    
    (map-set meetings
      { meeting-id: meeting-id }
      (merge meeting {
        start-time: current-time,
        end-time: (+ current-time (get duration meeting)),
        status: "active"
      })
    )
    
    (ok true)
  )
)

;; End a meeting and calculate overtime
(define-public (end-meeting (meeting-id uint))
  (let (
    (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
    (current-time stacks-block-height)
    (overtime (calculate-overtime (get end-time meeting) current-time))
  )
    (asserts! (is-eq (get organizer meeting) tx-sender) err-owner-only)
    (asserts! (is-eq (get status meeting) "active") err-invalid-status)
    
    (map-set meetings
      { meeting-id: meeting-id }
      (merge meeting {
        actual-end-time: current-time,
        overtime-minutes: overtime,
        status: "ended"
      })
    )
    
    ;; Update overtime penalties if applicable
    (if (> overtime u0)
      (let (
        (current-penalty (default-to
          { total-overtime: u0, penalty-count: u0 }
          (map-get? overtime-penalties { organizer: tx-sender })
        ))
      )
        (map-set overtime-penalties
          { organizer: tx-sender }
          {
            total-overtime: (+ (get total-overtime current-penalty) overtime),
            penalty-count: (+ (get penalty-count current-penalty) u1)
          }
        )
      )
      true
    )
    
    ;; Update organizer statistics
    (update-organizer-stats tx-sender overtime)
    
    (ok { overtime: overtime, on-time: (is-eq overtime u0) })
  )
)

;; Add participant to meeting
(define-public (add-participant (meeting-id uint) (participant principal))
  (let (
    (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
  )
    (asserts! (is-eq (get organizer meeting) tx-sender) err-owner-only)
    
    (map-set meeting-participants
      { meeting-id: meeting-id, participant: participant }
      { joined-at: stacks-block-height, active: true }
    )
    
    (ok true)
  )
)

;; Cancel a meeting
(define-public (cancel-meeting (meeting-id uint))
  (let (
    (meeting (unwrap! (map-get? meetings { meeting-id: meeting-id }) err-not-found))
  )
    (asserts! (is-eq (get organizer meeting) tx-sender) err-owner-only)
    (asserts! (not (is-eq (get status meeting) "ended")) err-meeting-ended)
    
    (map-set meetings
      { meeting-id: meeting-id }
      (merge meeting { status: "cancelled" })
    )
    
    (ok true)
  )
)

;; Read-only Functions

;; Get meeting details
(define-read-only (get-meeting (meeting-id uint))
  (map-get? meetings { meeting-id: meeting-id })
)

;; Get overtime penalties for organizer
(define-read-only (get-overtime-penalties (organizer principal))
  (map-get? overtime-penalties { organizer: organizer })
)

;; Get organizer statistics
(define-read-only (get-organizer-stats (organizer principal))
  (map-get? organizer-stats { organizer: organizer })
)

;; Check if participant is in meeting
(define-read-only (is-participant (meeting-id uint) (participant principal))
  (map-get? meeting-participants { meeting-id: meeting-id, participant: participant })
)

;; Get current meeting nonce
(define-read-only (get-meeting-count)
  (ok (var-get meeting-nonce))
)

;; Check if meeting is within time limit
(define-read-only (is-within-time-limit (meeting-id uint))
  (match (map-get? meetings { meeting-id: meeting-id })
    meeting (ok (and 
      (is-eq (get status meeting) "active")
      (<= stacks-block-height (get end-time meeting))
    ))
    err-not-found
  )
)

