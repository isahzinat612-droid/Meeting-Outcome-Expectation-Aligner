;; silent-nod-decoder
;; Translates quiet head-bobs into consent, dissent, or 'I'm emailing'
;; Interprets and records participant engagement levels during meetings

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-not-found (err u301))
(define-constant err-invalid-response (err u302))
(define-constant err-meeting-not-found (err u303))
(define-constant err-already-responded (err u304))
(define-constant err-not-participant (err u305))

;; Response types
(define-constant response-consent "consent")
(define-constant response-dissent "dissent")
(define-constant response-neutral "neutral")
(define-constant response-emailing "emailing")
(define-constant response-confused "confused")

;; Engagement levels
(define-constant engagement-high u3)
(define-constant engagement-medium u2)
(define-constant engagement-low u1)
(define-constant engagement-none u0)

;; Data Variables
(define-data-var response-nonce uint u0)

;; Participant responses per meeting
(define-map participant-responses
  { meeting-id: uint, participant: principal }
  {
    response-type: (string-ascii 20),
    engagement-level: uint,
    timestamp: uint,
    response-count: uint,
    is-active: bool
  }
)

;; Meeting engagement statistics
(define-map meeting-engagement
  { meeting-id: uint }
  {
    total-participants: uint,
    consent-count: uint,
    dissent-count: uint,
    neutral-count: uint,
    emailing-count: uint,
    confused-count: uint,
    average-engagement: uint
  }
)

;; Individual participant statistics
(define-map participant-stats
  { participant: principal }
  {
    total-meetings: uint,
    total-responses: uint,
    consent-given: uint,
    dissent-given: uint,
    average-engagement: uint,
    active-participant: bool
  }
)

;; Response history tracking
(define-map response-history
  { meeting-id: uint, participant: principal, response-id: uint }
  {
    response-type: (string-ascii 20),
    timestamp: uint,
    note: (string-ascii 150)
  }
)

;; Response counter per participant per meeting
(define-map response-counters
  { meeting-id: uint, participant: principal }
  { count: uint }
)

;; Private Functions

(define-private (is-valid-response-type (response (string-ascii 20)))
  (or
    (is-eq response response-consent)
    (is-eq response response-dissent)
    (is-eq response response-neutral)
    (is-eq response response-emailing)
    (is-eq response response-confused)
  )
)

(define-private (is-valid-engagement (level uint))
  (and (>= level engagement-none) (<= level engagement-high))
)

(define-private (calculate-average-engagement (total uint) (count uint))
  (if (is-eq count u0)
    u0
    (/ total count)
  )
)

(define-private (increment-response-type-count 
  (meeting-stats (tuple 
    (total-participants uint)
    (consent-count uint)
    (dissent-count uint)
    (neutral-count uint)
    (emailing-count uint)
    (confused-count uint)
    (average-engagement uint)
  ))
  (response-type (string-ascii 20)))
  (merge meeting-stats {
    consent-count: (if (is-eq response-type response-consent)
      (+ (get consent-count meeting-stats) u1)
      (get consent-count meeting-stats)
    ),
    dissent-count: (if (is-eq response-type response-dissent)
      (+ (get dissent-count meeting-stats) u1)
      (get dissent-count meeting-stats)
    ),
    neutral-count: (if (is-eq response-type response-neutral)
      (+ (get neutral-count meeting-stats) u1)
      (get neutral-count meeting-stats)
    ),
    emailing-count: (if (is-eq response-type response-emailing)
      (+ (get emailing-count meeting-stats) u1)
      (get emailing-count meeting-stats)
    ),
    confused-count: (if (is-eq response-type response-confused)
      (+ (get confused-count meeting-stats) u1)
      (get confused-count meeting-stats)
    )
  })
)

;; Public Functions

;; Record a participant's response
(define-public (record-response 
  (meeting-id uint)
  (response-type (string-ascii 20))
  (engagement-level uint))
  (let (
    (current-time stacks-block-height)
    (counter (default-to
      { count: u0 }
      (map-get? response-counters { meeting-id: meeting-id, participant: tx-sender })
    ))
    (response-id (+ (get count counter) u1))
  )
    (asserts! (is-valid-response-type response-type) err-invalid-response)
    (asserts! (is-valid-engagement engagement-level) err-invalid-response)
    
    ;; Record or update participant response
    (map-set participant-responses
      { meeting-id: meeting-id, participant: tx-sender }
      {
        response-type: response-type,
        engagement-level: engagement-level,
        timestamp: current-time,
        response-count: response-id,
        is-active: true
      }
    )
    
    ;; Store in response history
    (map-set response-history
      { meeting-id: meeting-id, participant: tx-sender, response-id: response-id }
      {
        response-type: response-type,
        timestamp: current-time,
        note: ""
      }
    )
    
    ;; Update counter
    (map-set response-counters
      { meeting-id: meeting-id, participant: tx-sender }
      { count: response-id }
    )
    
    ;; Update meeting engagement stats
    (let (
      (meeting-stats (default-to
        { 
          total-participants: u0,
          consent-count: u0,
          dissent-count: u0,
          neutral-count: u0,
          emailing-count: u0,
          confused-count: u0,
          average-engagement: u0
        }
        (map-get? meeting-engagement { meeting-id: meeting-id })
      ))
      (updated-stats (increment-response-type-count meeting-stats response-type))
    )
      (map-set meeting-engagement
        { meeting-id: meeting-id }
        (if (is-eq response-id u1)
          (merge updated-stats {
            total-participants: (+ (get total-participants meeting-stats) u1)
          })
          updated-stats
        )
      )
    )
    
    ;; Update participant statistics
    (let (
      (participant-stat (default-to
        {
          total-meetings: u0,
          total-responses: u0,
          consent-given: u0,
          dissent-given: u0,
          average-engagement: u0,
          active-participant: true
        }
        (map-get? participant-stats { participant: tx-sender })
      ))
    )
      (map-set participant-stats
        { participant: tx-sender }
        {
          total-meetings: (if (is-eq response-id u1)
            (+ (get total-meetings participant-stat) u1)
            (get total-meetings participant-stat)
          ),
          total-responses: (+ (get total-responses participant-stat) u1),
          consent-given: (if (is-eq response-type response-consent)
            (+ (get consent-given participant-stat) u1)
            (get consent-given participant-stat)
          ),
          dissent-given: (if (is-eq response-type response-dissent)
            (+ (get dissent-given participant-stat) u1)
            (get dissent-given participant-stat)
          ),
          average-engagement: engagement-level,
          active-participant: true
        }
      )
    )
    
    (var-set response-nonce (+ (var-get response-nonce) u1))
    (ok response-id)
  )
)

;; Add a note to a response
(define-public (add-response-note 
  (meeting-id uint)
  (response-id uint)
  (note (string-ascii 150)))
  (let (
    (response (unwrap! 
      (map-get? response-history { 
        meeting-id: meeting-id, 
        participant: tx-sender, 
        response-id: response-id 
      })
      err-not-found
    ))
  )
    (map-set response-history
      { meeting-id: meeting-id, participant: tx-sender, response-id: response-id }
      (merge response { note: note })
    )
    
    (ok true)
  )
)

;; Update engagement level
(define-public (update-engagement 
  (meeting-id uint)
  (new-engagement uint))
  (let (
    (current-response (unwrap! 
      (map-get? participant-responses { meeting-id: meeting-id, participant: tx-sender })
      err-not-found
    ))
  )
    (asserts! (is-valid-engagement new-engagement) err-invalid-response)
    
    (map-set participant-responses
      { meeting-id: meeting-id, participant: tx-sender }
      (merge current-response { 
        engagement-level: new-engagement,
        timestamp: stacks-block-height
      })
    )
    
    (ok true)
  )
)

;; Mark participant as inactive
(define-public (mark-inactive (meeting-id uint))
  (let (
    (current-response (unwrap! 
      (map-get? participant-responses { meeting-id: meeting-id, participant: tx-sender })
      err-not-found
    ))
  )
    (map-set participant-responses
      { meeting-id: meeting-id, participant: tx-sender }
      (merge current-response { 
        is-active: false,
        timestamp: stacks-block-height
      })
    )
    
    (ok true)
  )
)

;; Read-only Functions

;; Get participant response for a meeting
(define-read-only (get-participant-response (meeting-id uint) (participant principal))
  (map-get? participant-responses { meeting-id: meeting-id, participant: participant })
)

;; Get meeting engagement statistics
(define-read-only (get-meeting-engagement (meeting-id uint))
  (map-get? meeting-engagement { meeting-id: meeting-id })
)

;; Get participant statistics
(define-read-only (get-participant-stats (participant principal))
  (map-get? participant-stats { participant: participant })
)

;; Get response history entry
(define-read-only (get-response-history 
  (meeting-id uint)
  (participant principal)
  (response-id uint))
  (map-get? response-history { 
    meeting-id: meeting-id, 
    participant: participant, 
    response-id: response-id 
  })
)

;; Get response count for participant in meeting
(define-read-only (get-response-count (meeting-id uint) (participant principal))
  (map-get? response-counters { meeting-id: meeting-id, participant: participant })
)

;; Get total responses recorded
(define-read-only (get-total-responses)
  (ok (var-get response-nonce))
)

;; Calculate consensus percentage
(define-read-only (get-consensus-percentage (meeting-id uint))
  (match (map-get? meeting-engagement { meeting-id: meeting-id })
    stats (let (
      (total (get total-participants stats))
      (consent (get consent-count stats))
    )
      (ok (if (is-eq total u0)
        u0
        (/ (* consent u100) total)
      ))
    )
    err-meeting-not-found
  )
)

;; Check if participant is engaged
(define-read-only (is-engaged (meeting-id uint) (participant principal))
  (match (map-get? participant-responses { meeting-id: meeting-id, participant: participant })
    response (ok (and
      (get is-active response)
      (>= (get engagement-level response) engagement-medium)
    ))
    err-not-found
  )
)

