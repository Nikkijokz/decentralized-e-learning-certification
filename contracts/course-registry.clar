;; course-registry
;; Smart contract to register online courses and completion criteria

;; Constants
(define-constant CONTRACT-ADMIN tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u3001))
(define-constant ERR-COURSE-NOT-FOUND (err u3002))
(define-constant ERR-COURSE-EXISTS (err u3003))
(define-constant ERR-INVALID-PARAMS (err u3004))
(define-constant ERR-NOT-ENROLLED (err u3005))
(define-constant ERR-ALREADY-ENROLLED (err u3006))
(define-constant ERR-COURSE-INACTIVE (err u3007))
(define-constant ERR-NOT-INSTRUCTOR (err u3008))
(define-constant ERR-INVALID-GRADE (err u3009))

;; Course status constants
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-INACTIVE u0)
(define-constant STATUS-COMPLETED u2)
(define-constant STATUS-ARCHIVED u3)

;; Data Variables
(define-data-var course-id-counter uint u0)
(define-data-var contract-paused bool false)
(define-data-var minimum-passing-grade uint u70)

;; Data Maps
(define-map courses
  { course-id: uint }
  {
    title: (string-ascii 200),
    description: (string-ascii 500),
    instructor: principal,
    institution: (string-ascii 100),
    duration-hours: uint,
    max-students: uint,
    current-enrolled: uint,
    passing-grade: uint,
    status: uint,
    created-at: uint,
    updated-at: uint
  }
)

(define-map enrollments
  { course-id: uint, student: principal }
  {
    enrolled-at: uint,
    progress: uint,
    final-grade: (optional uint),
    completion-status: uint,
    completed-at: (optional uint)
  }
)

(define-map instructors
  { instructor: principal }
  {
    name: (string-ascii 100),
    institution: (string-ascii 100),
    verified: bool,
    courses-taught: uint,
    average-rating: uint
  }
)

(define-map student-records
  { student: principal }
  {
    total-courses: uint,
    completed-courses: uint,
    total-credits: uint,
    average-grade: uint
  }
)

(define-map course-materials
  { course-id: uint, material-id: uint }
  {
    title: (string-ascii 200),
    content-type: (string-ascii 50),
    required: bool,
    order-index: uint
  }
)

(define-map course-assessments
  { course-id: uint, assessment-id: uint }
  {
    title: (string-ascii 200),
    weight: uint,
    max-score: uint,
    required: bool
  }
)

;; Public Functions

;; Register a new course
(define-public (register-course
    (title (string-ascii 200))
    (description (string-ascii 500))
    (institution (string-ascii 100))
    (duration-hours uint)
    (max-students uint)
    (passing-grade uint)
  )
  (let
    (
      (new-id (+ (var-get course-id-counter) u1))
      (current-time u1000)
    )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (> (len title) u0) ERR-INVALID-PARAMS)
    (asserts! (> duration-hours u0) ERR-INVALID-PARAMS)
    (asserts! (> max-students u0) ERR-INVALID-PARAMS)
    (asserts! (and (>= passing-grade u0) (<= passing-grade u100)) ERR-INVALID-GRADE)
    
    (map-set courses
      { course-id: new-id }
      {
        title: title,
        description: description,
        instructor: tx-sender,
        institution: institution,
        duration-hours: duration-hours,
        max-students: max-students,
        current-enrolled: u0,
        passing-grade: passing-grade,
        status: STATUS-ACTIVE,
        created-at: current-time,
        updated-at: current-time
      }
    )
    
    ;; Update instructor record
    (update-instructor-stats tx-sender)
    
    (var-set course-id-counter new-id)
    (ok new-id)
  )
)

;; Enroll student in course
(define-public (enroll-student (course-id uint))
  (let
    (
      (course (unwrap! (map-get? courses { course-id: course-id }) ERR-COURSE-NOT-FOUND))
      (current-time u1000)
    )
    (asserts! (is-eq (get status course) STATUS-ACTIVE) ERR-COURSE-INACTIVE)
    (asserts! (< (get current-enrolled course) (get max-students course)) ERR-INVALID-PARAMS)
    (asserts! (is-none (map-get? enrollments { course-id: course-id, student: tx-sender })) ERR-ALREADY-ENROLLED)
    
    (map-set enrollments
      { course-id: course-id, student: tx-sender }
      {
        enrolled-at: current-time,
        progress: u0,
        final-grade: none,
        completion-status: u0,
        completed-at: none
      }
    )
    
    ;; Update course enrollment count
    (map-set courses
      { course-id: course-id }
      (merge course {
        current-enrolled: (+ (get current-enrolled course) u1),
        updated-at: current-time
      })
    )
    
    (ok true)
  )
)

;; Update student progress
(define-public (update-progress (course-id uint) (student principal) (progress uint))
  (let
    (
      (course (unwrap! (map-get? courses { course-id: course-id }) ERR-COURSE-NOT-FOUND))
      (enrollment (unwrap! (map-get? enrollments { course-id: course-id, student: student }) ERR-NOT-ENROLLED))
    )
    (asserts! (or (is-eq tx-sender (get instructor course)) (is-eq tx-sender CONTRACT-ADMIN)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= progress u0) (<= progress u100)) ERR-INVALID-PARAMS)
    
    (map-set enrollments
      { course-id: course-id, student: student }
      (merge enrollment { progress: progress })
    )
    
    (ok true)
  )
)

;; Submit final grade
(define-public (submit-grade (course-id uint) (student principal) (grade uint))
  (let
    (
      (course (unwrap! (map-get? courses { course-id: course-id }) ERR-COURSE-NOT-FOUND))
      (enrollment (unwrap! (map-get? enrollments { course-id: course-id, student: student }) ERR-NOT-ENROLLED))
      (current-time u1000)
      (passed (>= grade (get passing-grade course)))
    )
    (asserts! (is-eq tx-sender (get instructor course)) ERR-NOT-INSTRUCTOR)
    (asserts! (and (>= grade u0) (<= grade u100)) ERR-INVALID-GRADE)
    
    (map-set enrollments
      { course-id: course-id, student: student }
      (merge enrollment {
        final-grade: (some grade),
        completion-status: (if passed u1 u0),
        completed-at: (some current-time),
        progress: u100
      })
    )
    
    (ok passed)
  )
)

;; Add course material
(define-public (add-course-material
    (course-id uint)
    (material-id uint)
    (title (string-ascii 200))
    (content-type (string-ascii 50))
    (required bool)
    (order-index uint)
  )
  (let
    (
      (course (unwrap! (map-get? courses { course-id: course-id }) ERR-COURSE-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get instructor course)) ERR-NOT-INSTRUCTOR)
    (asserts! (> (len title) u0) ERR-INVALID-PARAMS)
    
    (map-set course-materials
      { course-id: course-id, material-id: material-id }
      {
        title: title,
        content-type: content-type,
        required: required,
        order-index: order-index
      }
    )
    
    (ok true)
  )
)

;; Add course assessment
(define-public (add-assessment
    (course-id uint)
    (assessment-id uint)
    (title (string-ascii 200))
    (weight uint)
    (max-score uint)
    (required bool)
  )
  (let
    (
      (course (unwrap! (map-get? courses { course-id: course-id }) ERR-COURSE-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get instructor course)) ERR-NOT-INSTRUCTOR)
    (asserts! (> (len title) u0) ERR-INVALID-PARAMS)
    (asserts! (and (> weight u0) (<= weight u100)) ERR-INVALID-PARAMS)
    (asserts! (> max-score u0) ERR-INVALID-PARAMS)
    
    (map-set course-assessments
      { course-id: course-id, assessment-id: assessment-id }
      {
        title: title,
        weight: weight,
        max-score: max-score,
        required: required
      }
    )
    
    (ok true)
  )
)

;; Update course status
(define-public (update-course-status (course-id uint) (new-status uint))
  (let
    (
      (course (unwrap! (map-get? courses { course-id: course-id }) ERR-COURSE-NOT-FOUND))
      (current-time u1000)
    )
    (asserts! (or (is-eq tx-sender (get instructor course)) (is-eq tx-sender CONTRACT-ADMIN)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= new-status u0) (<= new-status u3)) ERR-INVALID-PARAMS)
    
    (map-set courses
      { course-id: course-id }
      (merge course {
        status: new-status,
        updated-at: current-time
      })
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

;; Get course details
(define-read-only (get-course (course-id uint))
  (map-get? courses { course-id: course-id })
)

;; Get enrollment details
(define-read-only (get-enrollment (course-id uint) (student principal))
  (map-get? enrollments { course-id: course-id, student: student })
)

;; Get instructor info
(define-read-only (get-instructor-info (instructor principal))
  (map-get? instructors { instructor: instructor })
)

;; Get student record
(define-read-only (get-student-record (student principal))
  (map-get? student-records { student: student })
)

;; Get course material
(define-read-only (get-course-material (course-id uint) (material-id uint))
  (map-get? course-materials { course-id: course-id, material-id: material-id })
)

;; Get course assessment
(define-read-only (get-course-assessment (course-id uint) (assessment-id uint))
  (map-get? course-assessments { course-id: course-id, assessment-id: assessment-id })
)

;; Get course counter
(define-read-only (get-course-counter)
  (var-get course-id-counter)
)

;; Check if contract is paused
(define-read-only (is-paused)
  (var-get contract-paused)
)

;; Get minimum passing grade
(define-read-only (get-minimum-passing-grade)
  (var-get minimum-passing-grade)
)

;; Private functions

;; Update instructor statistics
(define-private (update-instructor-stats (instructor principal))
  (let
    (
      (current-stats (default-to
        { name: "", institution: "", verified: false, courses-taught: u0, average-rating: u0 }
        (map-get? instructors { instructor: instructor })
      ))
    )
    (map-set instructors
      { instructor: instructor }
      (merge current-stats {
        courses-taught: (+ (get courses-taught current-stats) u1)
      })
    )
  )
)

;; Update student statistics
(define-private (update-student-stats (student principal) (completed bool) (grade uint))
  (let
    (
      (current-stats (default-to
        { total-courses: u0, completed-courses: u0, total-credits: u0, average-grade: u0 }
        (map-get? student-records { student: student })
      ))
      (new-completed (if completed (+ (get completed-courses current-stats) u1) (get completed-courses current-stats)))
      (new-total (+ (get total-courses current-stats) u1))
    )
    (map-set student-records
      { student: student }
      (merge current-stats {
        total-courses: new-total,
        completed-courses: new-completed,
        average-grade: (if completed (/ (+ (* (get average-grade current-stats) (get completed-courses current-stats)) grade) new-completed) (get average-grade current-stats))
      })
    )
    (ok true)
  )
)

