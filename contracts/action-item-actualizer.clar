;; action-item-actualizer
;; Converts 'let's circle back' into an actual owner and date
;; Transforms vague meeting outcomes into concrete, actionable tasks

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-deadline (err u202))
(define-constant err-already-completed (err u203))
(define-constant err-invalid-status (err u204))
(define-constant err-not-owner (err u205))
(define-constant err-expired (err u206))

;; Action item status: pending, in-progress, completed, cancelled, overdue
(define-constant status-pending "pending")
(define-constant status-in-progress "in-progress")
(define-constant status-completed "completed")
(define-constant status-cancelled "cancelled")
(define-constant status-overdue "overdue")

;; Data Variables
(define-data-var action-item-nonce uint u0)

;; Action items storage
(define-map action-items
  { action-id: uint }
  {
    meeting-id: uint,
    description: (string-ascii 200),
    owner: principal,
    assignee: principal,
    deadline: uint,
    status: (string-ascii 20),
    created-at: uint,
    completed-at: uint,
    priority: uint
  }
)

;; Track action items by meeting
(define-map meeting-actions
  { meeting-id: uint }
  { action-count: uint, completed-count: uint }
)

;; Track action items by assignee
(define-map assignee-actions
  { assignee: principal }
  { 
    total-assigned: uint,
    completed: uint,
    overdue: uint,
    completion-rate: uint
  }
)

;; Action item comments/updates
(define-map action-updates
  { action-id: uint, update-id: uint }
  {
    updater: principal,
    comment: (string-ascii 300),
    timestamp: uint
  }
)

;; Update counter per action
(define-map update-counter
  { action-id: uint }
  { count: uint }
)

;; Private Functions

(define-private (is-valid-deadline (deadline uint))
  (> deadline stacks-block-height)
)

(define-private (is-overdue (deadline uint))
  (> stacks-block-height deadline)
)

(define-private (calculate-completion-rate (completed uint) (total uint))
  (if (is-eq total u0)
    u0
    (/ (* completed u100) total)
  )
)

(define-private (update-assignee-stats 
  (assignee principal) 
  (is-complete bool) 
  (overdue-flag bool))
  (let (
    (current-stats (default-to
      { total-assigned: u0, completed: u0, overdue: u0, completion-rate: u0 }
      (map-get? assignee-actions { assignee: assignee })
    ))
    (new-total (+ (get total-assigned current-stats) u1))
    (new-completed (if is-complete 
      (+ (get completed current-stats) u1)
      (get completed current-stats)
    ))
    (new-overdue (if overdue-flag
      (+ (get overdue current-stats) u1)
      (get overdue current-stats)
    ))
  )
    (map-set assignee-actions
      { assignee: assignee }
      {
        total-assigned: new-total,
        completed: new-completed,
        overdue: new-overdue,
        completion-rate: (calculate-completion-rate new-completed new-total)
      }
    )
  )
)

;; Public Functions

;; Create a new action item
(define-public (create-action-item 
  (meeting-id uint)
  (description (string-ascii 200))
  (assignee principal)
  (deadline uint)
  (priority uint))
  (let (
    (action-id (+ (var-get action-item-nonce) u1))
    (current-time stacks-block-height)
  )
    (asserts! (is-valid-deadline deadline) err-invalid-deadline)
    (asserts! (<= priority u5) err-invalid-status)
    
    (map-set action-items
      { action-id: action-id }
      {
        meeting-id: meeting-id,
        description: description,
        owner: tx-sender,
        assignee: assignee,
        deadline: deadline,
        status: status-pending,
        created-at: current-time,
        completed-at: u0,
        priority: priority
      }
    )
    
    ;; Update meeting action count
    (let (
      (meeting-stats (default-to
        { action-count: u0, completed-count: u0 }
        (map-get? meeting-actions { meeting-id: meeting-id })
      ))
    )
      (map-set meeting-actions
        { meeting-id: meeting-id }
        {
          action-count: (+ (get action-count meeting-stats) u1),
          completed-count: (get completed-count meeting-stats)
        }
      )
    )
    
    ;; Initialize update counter
    (map-set update-counter
      { action-id: action-id }
      { count: u0 }
    )
    
    ;; Update assignee stats
    (update-assignee-stats assignee false false)
    
    (var-set action-item-nonce action-id)
    (ok action-id)
  )
)

;; Update action item status
(define-public (update-status (action-id uint) (new-status (string-ascii 20)))
  (let (
    (action (unwrap! (map-get? action-items { action-id: action-id }) err-not-found))
  )
    (asserts! (or 
      (is-eq (get owner action) tx-sender)
      (is-eq (get assignee action) tx-sender)
    ) err-not-owner)
    
    (map-set action-items
      { action-id: action-id }
      (merge action { status: new-status })
    )
    
    (ok true)
  )
)

;; Mark action item as completed
(define-public (complete-action (action-id uint))
  (let (
    (action (unwrap! (map-get? action-items { action-id: action-id }) err-not-found))
    (current-time stacks-block-height)
  )
    (asserts! (is-eq (get assignee action) tx-sender) err-not-owner)
    (asserts! (not (is-eq (get status action) status-completed)) err-already-completed)
    
    (map-set action-items
      { action-id: action-id }
      (merge action {
        status: status-completed,
        completed-at: current-time
      })
    )
    
    ;; Update meeting stats
    (let (
      (meeting-stats (unwrap! 
        (map-get? meeting-actions { meeting-id: (get meeting-id action) })
        err-not-found
      ))
    )
      (map-set meeting-actions
        { meeting-id: (get meeting-id action) }
        {
          action-count: (get action-count meeting-stats),
          completed-count: (+ (get completed-count meeting-stats) u1)
        }
      )
    )
    
    ;; Update assignee stats
    (update-assignee-stats (get assignee action) true false)
    
    (ok true)
  )
)

;; Add an update/comment to action item
(define-public (add-update (action-id uint) (comment (string-ascii 300)))
  (let (
    (action (unwrap! (map-get? action-items { action-id: action-id }) err-not-found))
    (counter (unwrap! (map-get? update-counter { action-id: action-id }) err-not-found))
    (update-id (+ (get count counter) u1))
  )
    (asserts! (or
      (is-eq (get owner action) tx-sender)
      (is-eq (get assignee action) tx-sender)
    ) err-not-owner)
    
    (map-set action-updates
      { action-id: action-id, update-id: update-id }
      {
        updater: tx-sender,
        comment: comment,
        timestamp: stacks-block-height
      }
    )
    
    (map-set update-counter
      { action-id: action-id }
      { count: update-id }
    )
    
    (ok update-id)
  )
)

;; Reassign action item to new assignee
(define-public (reassign-action (action-id uint) (new-assignee principal))
  (let (
    (action (unwrap! (map-get? action-items { action-id: action-id }) err-not-found))
  )
    (asserts! (is-eq (get owner action) tx-sender) err-owner-only)
    (asserts! (not (is-eq (get status action) status-completed)) err-already-completed)
    
    (map-set action-items
      { action-id: action-id }
      (merge action { assignee: new-assignee })
    )
    
    (ok true)
  )
)

;; Extend deadline
(define-public (extend-deadline (action-id uint) (new-deadline uint))
  (let (
    (action (unwrap! (map-get? action-items { action-id: action-id }) err-not-found))
  )
    (asserts! (is-eq (get owner action) tx-sender) err-owner-only)
    (asserts! (> new-deadline (get deadline action)) err-invalid-deadline)
    
    (map-set action-items
      { action-id: action-id }
      (merge action { deadline: new-deadline })
    )
    
    (ok true)
  )
)

;; Read-only Functions

;; Get action item details
(define-read-only (get-action-item (action-id uint))
  (map-get? action-items { action-id: action-id })
)

;; Get meeting action statistics
(define-read-only (get-meeting-stats (meeting-id uint))
  (map-get? meeting-actions { meeting-id: meeting-id })
)

;; Get assignee statistics
(define-read-only (get-assignee-stats (assignee principal))
  (map-get? assignee-actions { assignee: assignee })
)

;; Get action update
(define-read-only (get-update (action-id uint) (update-id uint))
  (map-get? action-updates { action-id: action-id, update-id: update-id })
)

;; Get total action items created
(define-read-only (get-total-actions)
  (ok (var-get action-item-nonce))
)

;; Check if action is overdue
(define-read-only (check-if-overdue (action-id uint))
  (match (map-get? action-items { action-id: action-id })
    action (ok (and
      (not (is-eq (get status action) status-completed))
      (is-overdue (get deadline action))
    ))
    err-not-found
  )
)

;; Get update count for action
(define-read-only (get-update-count (action-id uint))
  (map-get? update-counter { action-id: action-id })
)

