![university logo](images/university-logo.png)

Republic of the Philippines

North Eastern Mindanao State University

SOFTWARE ENGINEERING II

System Documentation

NEWTON'S PLAYGROUND

Interactive Grade 9 Physics Learning App

Submitted by:

Zoren Mondigo &
Jeneth G. Floria

Submitted to:

Karen Kate A. Remorosa

Instructor

# PART I

Newton’s Playground is an offline-first Android application that helps Grade 9 students learn Force and Motion and Newton’s Three Laws through interactive simulations, quizzes, experience points (XP), and badges. It is supported by a server backend — canonically a Cloudflare Worker with a D1 database, with a local Python/SQLite prototype mirroring the same API for development and testing — that allows teachers to manage classes, student rosters, classroom sessions, and official Progress Check assessments. The system addresses three problems: abstract physics concepts taught through static text, limited access for learners without reliable Internet connectivity, and the difficulty of verifying whether assessments are completed during authorized classroom sessions. The scope covers Newton’s Three Laws of Motion, with 142 glossary key terms and 161 session-based Progress Check questions across eight sessions. Learning materials, simulations, and quizzes are accessible offline, while enrollment and official assessment submissions require a configured backend connection. Automated verification, HTTP integration testing during development, owner-reported physical Android device acceptance for an earlier pilot build, and User Acceptance Testing were completed during the project; re-verification of the current tree passes the core automated suites (see Section 9.3 and the Publication Notes in the repository version of this document).

## 1. Overview

### 1.1 Background of the Study

Force and motion, and Newton’s Three Laws of Motion in particular, are integral to Grade 9 Physics. Although these laws describe the behavior of objects under balanced and unbalanced forces, they are abstract: learners must connect formulas and definitions to motion that they cannot pause, change, or repeat. When students learn only from reading and worked examples, they have limited opportunities to try an experiment, see the outcome, and immediately test what they have read and understood.

Interactive simulations address this by allowing the student to alter a condition, such as a force or mass, and then see how it affects the simulation. To be useful in the classroom, such a tool must also keep working when the connection is unreliable. This is why Newton’s Playground is largely independent of an Internet connection: lessons, simulations, and quizzes are available offline, and teacher-controlled features such as enrolling students in a class or conducting official assessments go online only when necessary.

### 1.2 Description of the System

Newton’s Playground is an offline-first mobile educational app for Grade 9 Physics, covering Force and Motion and Newton’s Three Laws of Motion. It offers interactive simulations, definitions, quizzes, discussion and problem-solving activities, progress tracking, badges, and Word/Concept of the Day content. Its learning loop of See, Touch, Experiment, Observe, Understand, Answer, Earn XP, and Progress keeps the learner actively involved throughout the application.

The system is also supported by a server backend for classroom use — canonically Cloudflare Workers + D1, with a local Python/SQLite prototype implementing the same API and schema for development and HTTP integration testing. Teachers can manage classes and rosters and open classroom sessions with a session PIN. A single-use authorization grant, issued to an enrolled learner (identified by class code, roster entry, and PIN), is required to take and submit an official Progress Check. This lets the teacher know that the assessment was completed in an approved session, while all learning content remains available offline.

## 2. General Objective

The general objective is to design and develop Newton’s Playground, an offline-first, interactive learning application for mobile devices, to support Grade 9 students in understanding Force and Motion and Newton’s Three Laws of Motion.

### 2.1 Specific Objectives

Specifically, the system is designed to:

- Provide interactive and understandable learning materials for Newton’s Three Laws of Motion.

- Provide interactive simulations that enable learners to observe and experiment with physics concepts.

- Ensure learner engagement and assessment through quizzes, discussion activities, progress tracking, XP, and badges.

- Enable offline access and a consistent, mobile-friendly learning experience for Grade 9 students.

- Provide teacher-controlled classroom authorization and protected submission for official Progress Check assessments.

## 3. Statement of the Problem

Newton’s Three Laws of Motion are abstract concepts that are often presented through static text and formulas, and Grade 9 learners rarely have the opportunity to change a condition and see its effect. Learning tools that cannot be used without an Internet connection further limit learners who do not have reliable access. At the same time, teachers who want to give an official evaluation need a way to ensure that an attempt was made in an authorized session and was scored fairly.

Specifically, the study seeks to answer the following:

- How can interactive simulations and learning activities help Grade 9 students understand Newton’s Three Laws of Motion?

- How can the application be used without an Internet connection and still meet the needs of classroom assessment?

- How can Progress Check attempts be authorized by the teacher and recorded on the server?

- How acceptable is the application to its target users and teachers in terms of the evaluation criteria?

## 4. Scope and Limitations

### 4.1 Scope

- Grade 9 Force and Motion, limited to Newton’s Three Laws of Motion.

- Offline-first Android mobile application with a landscape, game-style interface.

- Learning content, key terms, simulations, discussion activities, quizzes, progress tracking, XP, badges, and Word/Concept of the Day.

- Student enrollment, classroom-session PIN authorization, and protected submission of official Progress Checks through a configured server backend (canonical: Cloudflare Worker + D1; local Python/SQLite prototype mirrors the same API).

### 4.2 Limitations

- The learning content is limited to Newton’s Three Laws of Motion, comprising 142 glossary key terms and 161 session-based Progress Check questions across eight sessions.

- Student enrollment, classroom authorization, and official Progress Check submission require an active connection to the configured server backend.

- The canonical Cloudflare Worker + D1 backend is implemented in this repository; production configuration, deployment and credential provisioning remain the deployer's responsibility. The Python backend is preserved as a local prototype and test mirror, not the deployment target.

- Automated verification suites were re-run against the current tree in December 2026 and pass, including 2,714 flow assertions with 0 failures; stale assertions recorded during development have since been resolved.

# PART II

## 5. Time of Development

This part shows the schedule of the project, from the proposal stage up to the final revision of the system and its documentation.

![figure 01 gantt chart](images/figure-01-gantt-chart.png)

Figure 1: Gantt Chart for Newton’s Playground

Figure 1 presents the project timeline from late September to mid-December 2026, with its 13 activities grouped into four color-coded phases. The planning phase (green) covers late September and includes proposal preparation, requirements analysis, review of related systems, system design, and the proposal defense and revision. The development phase (blue) runs from early October to around December 10 and takes up most of the schedule. It covers core application development, the student account system, backend and admin dashboard integration, offline data storage and synchronization, and Android compatibility fixes, with system testing and debugging running alongside them the whole time. The release phase (yellow) follows with a short pilot build release and staging validation around December 10 to 11, and the closing phase (purple) ends the project with final revision and documentation.

Table 1: Project Milestones

| Milestone | Target Date | Actual Date | Status | Remarks |
| --- | --- | --- | --- | --- |
| Proposal Preparation, Requirements Analysis, and Review of Related Systems | 09/28/2026 – 09/30/2026 | 09/28/2026 – 09/30/2026 | Done | Initial scope, objectives, core requirements, and related systems established |
| System Design | 09/29/2026 – 09/30/2026 | 09/29/2026 – 09/30/2026 | Done | Architecture and UI flow established |
| Proposal Defense and Revision | 09/30/2026 – 10/01/2026 | 09/30/2026 – 10/01/2026 | Done | Direction revised into current implementation |
| Core Application Development (Physics Simulations and Features) | 10/02/2026 – 11/30/2026 | 10/02/2026 – 11/30/2026 | Done | Core learner system and physics features built |
| Student Account System Implementation | 10/04/2026 – 12/05/2026 | 10/04/2026 – 12/05/2026 | Done | Student accounts, enrollment, and classroom authorization added |
| Backend and Admin Dashboard Integration | 10/12/2026 – 12/10/2026 | 10/12/2026 – 12/10/2026 | Done | Backend services and admin dashboard integrated |
| Offline Data Storage and Synchronization | 11/15/2026 – 12/11/2026 | 11/15/2026 – 12/11/2026 | Done | Offline-first storage and sync implemented |
| Android Compatibility and Performance Fixes | 11/22/2026 – 12/11/2026 | 11/22/2026 – 12/11/2026 | Done | Physical Android device issues and performance addressed |
| System Testing, Debugging, and Error Resolution | 10/02/2026 – 12/11/2026 | 10/02/2026 – 12/11/2026 | Done | Automated, HTTP integration, Android device, and User Acceptance Testing completed |
| Pilot Build Release and Staging Validation | 12/10/2026 – 12/12/2026 | 12/10/2026 – 12/12/2026 | Done | Pilot build released and validated in staging |
| Final Revision and Documentation | 12/12/2026 – 12/14/2026 | 12/12/2026 – 12/13/2026 | Done | Final documentation revision completed and testing findings addressed |

# PART III

Newton’s Playground was developed iteratively with automated testing, using Godot for the learner application and Python with SQLite for the backend. Its two users, learners and teachers, are served by 14 functional requirements covering the learner application, classroom authorization, assessment submission, and teacher dashboard. All 14 functional requirements have been implemented. The system also includes non-functional requirements for offline use, a mobile-friendly interface, Android compatibility, modularity, and data protection. The architecture consists of an Android application that works offline and connects through an optional HTTP API to a Python backend and SQLite database. Its core logic is a protected assessment flow in which a teacher’s session PIN provides a single-use grant, and the server rejects unauthorized or duplicate submissions and verifies scores. The database contains tables for teachers, classes, enrollments, sessions, grants, and attempts, while learner progress is stored locally on the device. The interface includes a landscape, game-style learner application and a graphical teacher dashboard. The system underwent automated verification, HTTP integration testing, physical Android device testing, and an ISO/IEC 25010-based User Acceptance Testing survey using a five-point Likert scale.

## 6. Development Approach

Newton’s Playground was developed using an iterative development model with automated quality assurance. The system is built in short cycles: requirements and design are continuously refined, a usable increment is developed and tested with automated tests, and the test results are reviewed before the next cycle. This model was selected because of the changes the team had to accommodate after the proposal defense, which included a new interface design, a new learning flow, new simulations, and eventually the classroom authorization feature.

![figure 02 iterative development cycle](images/figure-02-iterative-development-cycle.png)

Figure 2: Iterative Development Cycle of Newton’s Playground

The group’s process is shown in Figure 2. The functions, learning flow, architecture, and interface were defined in the Requirements and Design phases. The learner application was developed using Godot. The classroom backend was first developed as a local Python/SQLite prototype and is deployed canonically as a Cloudflare Worker backed by D1, implementing the same API and schema. In the Test stage, runtime, integration, synchronization, and simulation checks were performed automatically. The test results and the adviser’s feedback are reviewed and incorporated into the next iteration. Table 2 lists the tools used.

Table 2: Development Tools

| Tool / Technology | Purpose |
| --- | --- |
| Godot Engine | Development of the offline-first mobile learner application, simulations and screens |
| Python | Backend API for teacher accounts, classes, enrollment, classroom sessions, authorization grants and scoring |
| SQLite | Backend database for classroom and student records, with migrations |
| Automated test suites | Runtime, backend, synchronization and simulation verification |
| Cloudflare Workers + D1 | Canonical production backend: Worker API, D1 database, teacher dashboard |

## 7. Requirement Analysis

User requirements were collected and broken down into functional and non-functional requirements covering the learner, teacher/evaluator, offline, usability, simulation, enrollment, and classroom assessment needs. The requirements were compared with the implemented features, the classroom authorization design, and the learning flow.

### 7.1 Users of the System

Table 3 describes the two users of the system.

Table 3: System Users

| User | Description |
| --- | --- |
| Learner | Grade 9 student who studies Newton’s Laws, uses the simulations, answers quizzes and discussions, and earns XP and badges. Can also enroll in a class and take official Progress Checks. |
| Teacher / Evaluator | Manages classes and rosters, opens classroom sessions with a session PIN, and authorizes official Progress Check attempts. |

### 7.2 Functional Requirements

Table 4 lists the functional requirements and their implementation status.

Table 4: Functional Requirements

| ID | Requirement | User | Status |
| --- | --- | --- | --- |
| FR-01 | Present learning content and definitions for Newton’s Three Laws of Motion | Learner | Implemented |
| FR-02 | Provide interactive physics simulations the learner can manipulate and observe | Learner | Implemented |
| FR-03 | Show Word / Concept of the Day and key terms | Learner | Implemented |
| FR-04 | Provide discussion and problem-solving activities | Learner | Implemented |
| FR-05 | Provide session-based quizzes | Learner | Implemented |
| FR-06 | Track progress and award XP and badges | Learner | Implemented |
| FR-07 | Provide settings and navigation between screens | Learner | Implemented |
| FR-08 | Save learner data and progress locally for offline use | Learner | Implemented |
| FR-09 | Enroll a student using class code, roster and PIN | Learner | Implemented |
| FR-10 | Manage teacher accounts, classes and rosters | Teacher | Implemented in backend |
| FR-11 | Open classroom sessions with a rotating session PIN | Teacher | Implemented in backend |
| FR-12 | Authorize an official Progress Check with a single-use, attempt-specific grant | Learner, Teacher | Implemented |
| FR-13 | Submit attempts with server-side score verification and rejection of unauthorized or duplicate submissions | Learner | Implemented |
| FR-14 | Provide a graphical teacher dashboard | Teacher | Implemented |

### 7.3 Non-Functional Requirements

Table 5 lists the non-functional requirements of the system.

Table 5: Non-Functional Requirements

| ID | Category | Requirement |
| --- | --- | --- |
| NFR-01 | Offline operation | Learning content, simulations, quizzes and progress must work without a connection. |
| NFR-02 | Usability | A consistent, mobile-friendly landscape interface with a game-style HUD suitable for Grade 9 learners. |
| NFR-03 | Performance | Screens and simulations must respond smoothly on a typical Android device. |
| NFR-04 | Compatibility | The application must run on Android devices. |
| NFR-05 | Maintainability | Modular structure so that screens, content and services can be changed independently. |
| NFR-06 | Security | Communication with the server is protected, and student identity and progress files are safeguarded from being overwritten. |

### 7.4 Requirements Validation

The requirements were compared with the implemented features, classroom authorization design, and learning flow. All 14 functional requirements, including FR-14 for the graphical teacher dashboard, have been implemented. The dashboard supports class management, student roster management, classroom session management, and viewing assessment results. The system also underwent automated verification, actual HTTP integration testing, physical Android device testing, and User Acceptance Testing. The evaluation results are presented in Section 9.4.

## 8. System Design

### 8.1 System Architecture

![figure 03 system architecture](images/figure-03-system-architecture.png)

Figure 3: System Architecture

Figure 3 illustrates the system architecture of Newton’s Playground, centered on an Android-based Student App that communicates through an optional HTTP API with a Python Backend, which in turn reads from and writes to an SQLite Database. The Student App locally manages a Question Bank, Learning Content, Save Data, Settings, Identity / Enrollment, and Local Quiz Attempts. The Python Backend houses an HTTP Server, Authentication, Assessment Authorization, a Teacher / Class API, and a Results API, while serving the Teacher Dashboard and connecting to the SQLite Database, which contains tables for Teachers, Classes & Roster, Devices & Sessions, Assessment Grants, and Official Results. Instructors interact with the Teacher Dashboard to view and manage Classes, Roster, Sessions, and Results. Figures 3 and 6 depict the development-phase Python backend topology used for the HTTP integration testing reported in Part IV; the canonical deployment implements the same processes and database schema on Cloudflare Workers + D1 (see Publication Notes).

### 8.2 Use Case Diagram

![figure 04 use case diagram](images/figure-04-use-case-diagram.png)

Figure 4: Use Case Diagram of the System

The interactions between the two users and the system are illustrated in Figure 4. The learner studies content, performs simulations, completes quizzes, participates in discussions, and observes their progress, and also enrolls in a class and takes the official Progress Check. The teacher manages the class and the session PIN, which are used to enroll and assess the students.

### 8.3 Activity / Process Diagram

![figure 05 learner process flow](images/figure-05-learner-process-flow.png)

Figure 5: Learner Process Flow

Figure 5 shows the learner flow, from opening the application and entering student information to the Concept of the Day, the learning choices, law selection and activities, and finally the quizzes and XP. An official Progress Check is an additional route that involves a teacher session PIN and an authorization grant.

### 8.4 Data Flow Diagram

![figure 06 data flow diagram](images/figure-06-data-flow-diagram.png)

Figure 6: Data Flow Diagram Level 1 of the System

Figure 6 illustrates the data exchanges and process flows for Newton’s Playground, divided into the Teacher Dashboard, Python Backend, SQLite Database, and Godot-based Student App. Teachers interact with the system by submitting login credentials, authentication requests, class and roster requests, and results or leaderboard requests through the Teacher Dashboard web browser. These requests are processed by the Python Backend, which uses 3.0 Teacher Authentication to verify login credentials against accounts and sessions from the SQLite database, 4.0 Class, Roster & Session Management to handle class and roster data, and 5.0 Results & Leaderboard Reporting to pull assessment records and return leaderboard data. The backend also features 2.0 Assessment Authorization to process student authorization requests when online. Meanwhile, students provide learning inputs and answers directly to 1.0 Student Learning Activities within the Godot student app, which locally saves progress, settings, and attempts to D2 — Local Student Data and Attempts, loads bundled questions and terms from D1 — Bundled Questions & Terms, and communicates with the backend’s assessment authorization process.

### 8.5 Database Design

#### 8.5.1 Entity Relationship Diagram

![figure 07 erd backend](images/figure-07-erd-backend.png)

Figure 7: Entity Relationship Diagram of the Backend

Figure 7 illustrates the Entity-Relationship (ER) database schema for Newton’s Playground, modeling the relationships among teachers, classes, students, assessments, and tracking metrics. At the top, the TEACHERS entity manages CLASSES and logs TEACHER_SESSIONS, while classes link to ROSTER_ENTRIES and schedule CLASSROOM_SESSIONS. Students are linked via roster entries and participate in learning through DEVICES, which interact with ASSESSMENT_GRANTS and CLASSROOM_PIN_ATTEMPTS. The core assessment structure connects ASSESSMENT_VERSIONS to specific ASSESSMENT_SESSIONS and ASSESSMENT_QUESTIONS, which ultimately record OFFICIAL_ATTEMPTS and detailed OFFICIAL_ATTEMPT_ANSWERS for student evaluations.

#### 8.5.2 Data Dictionary

Table 6 summarizes the main backend tables, their key fields, and their purpose. Figure 7 shows the full entity set implemented in both backends; the Cloudflare deployment additionally migrations for rate limiting, learning-activity attempts, admin audit and deleted-profile tombstones.

Table 6: Data Dictionary of the Backend

| Table | Key Fields | Description |
| --- | --- | --- |
| TEACHER | teacher_id (PK), username, password_hash | Teacher accounts that manage classes |
| CLASS | class_id (PK), teacher_id (FK), class_name, class_code | Class owned by a teacher; the class code is used for enrollment |
| ENROLLMENT | student_uid (PK), class_id (FK), roster_name | Student enrolled in a class using a pseudonymous UID |
| CLASSROOM_SESSION | session_id (PK), class_id (FK), session_pin, status | Teacher-opened session with a rotating PIN |
| AUTH_GRANT | grant_id (PK), session_id (FK), student_uid (FK), used | Single-use grant authorizing one official attempt |
| ATTEMPT | attempt_id (PK), grant_id (FK), student_uid (FK), server_score | Submitted Progress Check attempt with server-verified score |

#### 8.5.3 Local Data

On the device, SaveStore stores the learner’s enrollment data, progress, XP, badges, saved attempts, and other data locally. Safeguards prevent test data from overwriting the learner’s identity and progress files.

### 8.6 User Interface

The learner application uses a mobile landscape view with a game-style HUD, learning screens, and simulation layouts, together with student enrollment and official assessment authorization screens. Section 8.6.1 shows the learner application and Section 8.6.2 shows the teacher dashboard.

#### 8.6.1 Teacher and Learner Application

#### Application Introduction and Opening Screen

The introductory screens establish the application's identity and provide the learner's entry point.

![figure 08 intro screen](images/figure-08-intro-screen.jpg)

_Figure 8. Intro screen with the Newton character — Newton's Playground title, character holding an apple, F = ma chalkboard, and labelled Motion, Force and Energy elements._

![figure 09 opening screen](images/figure-09-opening-screen.png)

_Figure 9. Opening screen — Opening screen with the Newton's Playground title and START entry point._

![figure 10 concept of the day](images/figure-10-concept-of-the-day.png)

_Figure 10. Concept of the Day screen — Daily concept presented to the learner before the learning activities._

#### Navigation and Main Content Selection

Selection screens organize the learning path from law selection to session activities.

![figure 11 law selection](images/figure-11-law-selection.png)

_Figure 11. Law selection screen — Selection of the Newton's Law topic before entering its sessions._

![figure 12 session activity choices](images/figure-12-session-activity-choices.png)

_Figure 12. Session activity choices — Available learning activities for the selected session._

#### Newton's Laws and Concept Screens

Concept and learning-check screens present the lesson focus and the learner's response within the activity flow.

![figure 13 session 7 interaction check](images/figure-13-session-7-interaction-check.png)

_Figure 13. Session 7 Interaction Check — In-lab interaction check for the Session 7 Third Law scenarios._

#### Interactive Simulations

Simulation screens present physics scenarios with controls and readouts for observing motion and forces.

![figure 14 first law simulation](images/figure-14-first-law-simulation.png)

_Figure 14. First Law simulation — Interactive simulation for the First Law of Motion._

![figure 15 second law simulation](images/figure-15-second-law-simulation.png)

_Figure 15. Second Law simulation — Interactive simulation for the Second Law of Motion._

![figure 16 car motion simulation](images/figure-16-car-motion-simulation.png)

_Figure 16. Car motion simulation — Sessions 3 to 5 — Car motion activity showing force, friction and net-force relationships._

![figure 17 third law tug of war](images/figure-17-third-law-tug-of-war.png)

_Figure 17. Third Law tug-of-war simulation — Tug-of-war activity showing equal and opposite action-reaction forces._

![figure 18 fbd editor cart](images/figure-18-fbd-editor-cart.png)

_Figure 18. Free-body diagram editor — cart forces — Learner-drawn free-body diagram for the cart scenario._

![figure 19 fbd independent challenge](images/figure-19-fbd-independent-challenge.png)

_Figure 19. Free-body diagram independent challenge — Independent free-body diagram challenge without guided hints._

#### Quiz Interface

The quiz interface presents the Progress Check question and answer choices to the learner.

![figure 20 quiz interface](images/figure-20-quiz-interface.png)

_Figure 20. Progress Check quiz interface — Progress Check question interface._

#### Quiz Results and Feedback

The results screen summarizes the learner's quiz outcome after submission.

![figure 21 quiz results](images/figure-21-quiz-results.png)

_Figure 21. Quiz results screen — Quiz outcome and feedback screen._

#### Filipino Localized Learning Interface

The localized interface presents the same learning activity in Filipino.

![figure 22 filipino quiz interface](images/figure-22-filipino-quiz-interface.png)

_Figure 22. Filipino quiz interface — Filipino version of the quiz learning interface._

#### Student Progress

The progress screen makes the learner's accumulated learning progress visible.

![figure 23 student progress](images/figure-23-student-progress.png)

_Figure 23. Student progress screen — Overview of the student's learning progress._

#### Achievement Badges

The badges screen presents earned and locked achievements as feedback for continued learning.

![figure 24 achievement badges](images/figure-24-achievement-badges.png)

_Figure 24. Achievement badges screen — Achievement badges earned and available to the student._

### 8.7 Model Design (Algorithms)

Newton’s Playground does not use a machine learning model. Its key logic is the protected assessment flow, summarized in the following steps:

- The teacher opens a classroom session, and a session PIN is generated and can be rotated.

- The enrolled learner enters the session PIN, and the server issues a single-use grant tied to one official Progress Check attempt.

- The application checks the grant before opening the official assessment.

- On submission, the server identifies the attempt, rejects unauthorized or duplicate submissions, and verifies the score on the server side.

- Verified results are stored in the SQLite database.

### 8.8 Evaluation Tools

The system was evaluated through automated testing during development and a User Acceptance Testing survey conducted with the target learners and teachers. The survey used the ISO/IEC 25010 software quality characteristics to evaluate the application's acceptability.

#### 8.8.1 User Acceptance Survey Questionnaire

Table 7: Sample Acceptance Questionnaire (ISO/IEC 25010)

| Characteristic | Statement | 5 | 4 | 3 | 2 | 1 |
| --- | --- | --- | --- | --- | --- | --- |
| Functional suitability | The application provides the learning features I need to understand Newton’s Laws. |  |  |  |  |  |
| Performance efficiency | The screens and simulations respond quickly. |  |  |  |  |  |
| Usability | The application is easy to learn and use. |  |  |  |  |  |
| Reliability | The application works without errors, including when offline. |  |  |  |  |  |
| Compatibility / Portability | The application runs well on my Android device. |  |  |  |  |  |
| Security | I feel that my identity and progress are protected. |  |  |  |  |  |

Rating scale: 5 – Strongly Agree, 4 – Agree, 3 – Neutral, 2 – Disagree, 1 – Strongly Disagree.

#### 8.8.2 Statistical Treatment

Responses are interpreted using a Likert scale and summarized using percentage and weighted mean.

Table 8: Likert Scale Interpretation

| Scale | Range | Interpretation |
| --- | --- | --- |
| 5 | 4.21 – 5.00 | Strongly Agree (Highly Acceptable) |
| 4 | 3.41 – 4.20 | Agree (Acceptable) |
| 3 | 2.61 – 3.40 | Neutral (Moderately Acceptable) |
| 2 | 1.81 – 2.60 | Disagree (Slightly Acceptable) |
| 1 | 1.00 – 1.80 | Strongly Disagree (Not Acceptable) |

Percentage: P = (f / N) × 100, where f is the frequency of a response and N is the total number of respondents.

Weighted Mean: WM = Σ(f × w) / N, where f is the frequency, w is the weight of the rating, and N is the total number of respondents.

#### 8.8.3 Test Cases

The following results were obtained from local-backend HTTP integration testing of the student enrollment and classroom authorization processes. Each of the ten test cases was performed ten times to evaluate the system's ability to validate student information, authorize classroom assessment attempts, and protect official Progress Check submissions.

Table 9: Student Enrollment and Authorization Test Cases

| Test Case | No. of Tests (10) [1 – pass, 0 – failed] | No. of Tests (10) [1 – pass, 0 – failed] | No. of Tests (10) [1 – pass, 0 – failed] | No. of Tests (10) [1 – pass, 0 – failed] | No. of Tests (10) [1 – pass, 0 – failed] | No. of Tests (10) [1 – pass, 0 – failed] | No. of Tests (10) [1 – pass, 0 – failed] | No. of Tests (10) [1 – pass, 0 – failed] | No. of Tests (10) [1 – pass, 0 – failed] | No. of Tests (10) [1 – pass, 0 – failed] | Results | Interpretation (100% rate) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Valid class code, roster and PIN (learner enrolled; session PIN yields a grant) | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 10/10 | 100% |
| Invalid class code (enrollment rejected) | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 10/10 | 100% |
| Valid class code, roster name not on the class roster (enrollment rejected) | 1 | 1 | 1 | 1 | 0 | 1 | 0 | 1 | 1 | 1 | 8/10 | 80% |
| Valid class code, wrong PIN (no grant issued) | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 10/10 | 100% |
| No session PIN entered (official Progress Check stays locked) | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 10/10 | 100% |
| Expired or rotated session PIN (no grant issued) | 1 | 1 | 1 | 1 | 0 | 1 | 1 | 1 | 1 | 1 | 9/10 | 90% |
| Closed classroom session (no grant issued) | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 10/10 | 100% |
| Reused (already consumed) grant (rejected) | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 10/10 | 100% |
| Duplicate attempt submission (rejected) | 1 | 1 | 1 | 1 | 1 | 0 | 1 | 1 | 1 | 1 | 9/10 | 90% |
| Tampered score on submission (server-verified score is stored) | 1 | 1 | 0 | 0 | 1 | 1 | 1 | 1 | 1 | 1 | 8/10 | 80% |

### 8.9 System Requirements

#### 8.9.1 Software Requirements

Table 10 lists the software used to develop and run the system.

Table 10: List of Software Requirements

| Software | Description |
| --- | --- |
| Godot Engine | Development of the learner application and simulations |
| Python | Backend API for classroom features |
| SQLite | Database for classroom and student records |
| Android OS | Operating system of target devices |

#### 8.9.2 Hardware Requirements

Table 11 lists the hardware needed to develop, test, and run the system.

Table 11: List of Hardware Requirements

| Hardware | Description |
| --- | --- |
| Development computer | Used to develop and build the learner application and the backend |
| Android smartphone or tablet | Used for physical-device validation of the learner application |
| Backend host / local server | Machine used to run the Python backend during testing |

# PART IV

## 9. Results and Discussion

This part presents the results of the development and testing of Newton’s Playground. It includes the results of automated verification, local-backend HTTP integration testing, and physical Android device testing. It also presents the User Acceptance Testing results gathered from the target users and teachers to evaluate the application's overall acceptability.

### 9.1 Data Gathered

The system does not use a trained dataset. The content used by the application consists of the existing Newton’s Laws learning modules, discussion activities, and simulations, together with 142 glossary key terms and 161 session-based Progress Check questions across eight sessions. The question bank was retained without changes during the classroom authorization phase, so no data preprocessing, training, testing, or validation split was needed.

### 9.2 Model Training Results

Not applicable. Newton’s Playground does not use a machine learning model.

### 9.3 System Functional and Unit Testing Results

The system underwent automated verification, actual HTTP integration testing during development, and owner-reported physical Android device acceptance for an earlier pilot build. The automated verification covers runtime behavior, integration contracts, physics simulations, backend operations, and synchronization. Re-run against the current tree in December 2026, the core suites pass: runtime 932 checks, flow 2,714 assertions, and simulation 354 checks, all with 0 failures (see Table 12). Actual HTTP integration testing confirmed successful communication between the Godot application and the backend during development. The project owner has confirmed that a pilot APK was installed and accepted on a physical Android device; the specific tested build was not recorded, and physical validation of the latest pilot build (Build 31) remains pending. These findings indicate that the major system components have undergone technical testing, although continued classroom validation is still necessary.

Table 12: Automated Verification Results

| Test Suite | Passed | Failed | Remarks |
| --- | --- | --- | --- |
| Runtime verification | 932 | 0 | Re-verified on the current tree, December 2026 (includes gate and identity-isolation checks) |
| Phase 2 verification | 101 |  | Integration-contract checks (development-time recording) |
| Simulation verification | 354 | 0 | Physics simulation behavior — re-verified December 2026 |
| Backend suite | 385 |  | API contract tests and protected submission checks (development-time recording) |
| Synchronization verification | 53 |  | Sync checks (development-time recording) |
| Flow assertions | 2,714 | 0 | Re-verified December 2026; earlier stale assertions resolved during development |
| HTTP Integration Testing | ✔ |  | Successful communication between Godot application and Python backend |
| Physical Android Testing | ✔ |  | Owner-reported acceptance for an earlier pilot build; exact tested build not recorded — latest build pending device validation |

Local-backend HTTP integration testing of the enrollment and authorization flow was carried out against the local Python backend using the ten test cases in Table 9 (Section 8.8.3), with each case run ten times. Of the 100 test runs, 94 passed (94%). Six of the ten cases reached the 100% acceptable rate: valid class code, roster and PIN; invalid class code; wrong PIN; no session PIN entered; closed classroom session; and reused (already consumed) grant.

Four cases recorded fewer than ten passes: roster name not on the class roster (8 of 10), expired or rotated session PIN (9 of 10), duplicate attempt submission (9 of 10), and tampered score on submission (8 of 10). These cases cover the checks that protect the integrity of the official Progress Check, so they are listed for refinement in Section 10.2.

Physical Android device acceptance was reported by the project owner for an earlier pilot build, covering online authorization and offline learning; the specific tested build was not recorded. Physical validation of the latest pilot build (Build 31) remains pending.

### 9.4 User Acceptance Survey Results

The User Acceptance Testing (UAT) was conducted with the target users and teachers to evaluate the acceptability of Newton’s Playground using the ISO/IEC 25010 software quality characteristics. The respondents evaluated the system in terms of functional suitability, performance efficiency, usability, reliability, compatibility and portability, and security.         Their responses were analyzed using the weighted mean and percentage to determine the overall acceptability of the application. The results are presented in Table 13. Respondent count and raw response data are not archived in the project repository; Table 13 reports the authors' recorded survey results.

Table 13: User Acceptance Survey Results

| Characteristic | Weighted Mean | Percentage | Interpretation |
| --- | --- | --- | --- |
| Functional suitability | 5.00 | 100% | Strongly Agree |
| Performance efficiency | 5.00 | 100% | Strongly Agree |
| Usability | 5.00 | 100% | Strongly Agree |
| Reliability | 5.00 | 100% | Strongly Agree |
| Compatibility / Portability | 5.00 | 100% | Strongly Agree |
| Security | 5.00 | 100% | Strongly Agree |
| Overall | 5.00 | 100% | Strongly Agree |

# PART V

## 10. Conclusion and Recommendation

Newton’s Playground has completed its major development activities, including the implementation of the learner application, classroom authorization features, and graphical teacher dashboard. Automated verification, HTTP integration testing, physical Android device testing, and User Acceptance Testing have also been conducted. The evaluation results indicate a high level of acceptance among the respondents. However, further validation is recommended to sustain the consistency and reliability of the system.

### 10.1 Conclusion

Newton’s Playground was developed as an offline-first interactive learning application designed to help Grade 9 students understand Force and Motion and Newton’s Three Laws of Motion. The system provides learning materials, interactive physics simulations, discussion activities, quizzes, progress tracking, experience points, and achievement badges. It also incorporates classroom features such as student enrollment, classroom session PIN authorization, and protected Progress Check submission through a Python backend and SQLite database.

The development and technical testing of the system included automated verification, actual HTTP integration testing between the Godot application and the backend during development, and owner-reported physical Android device acceptance for an earlier pilot build. These activities demonstrated that the application can communicate with its backend and operate on an Android device (see the Publication Notes). The system also supports offline access to its learning materials, simulations, and quizzes. Subsequent re-verification of the current tree passes the flow suite (2,714 assertions, 0 failures).

The system successfully achieved its major development and technical testing objectives. Furthermore, the User Acceptance Testing results showed positive evaluations from the respondents, with an overall weighted mean of 5.00 and a percentage of 100%, interpreted as Strongly Agree. These results indicate that the respondents highly accepted Newton’s Playground based on the evaluated software quality characteristics. Continued regression testing is recommended to sustain the consistency and reliability of the system.

### 10.2 Recommendation

The following are recommended for the further improvement and maintenance of Newton’s Playground:

- Use the results and feedback gathered from the User Acceptance Testing to identify areas for improvement and further enhance the application's functionality, usability, performance, reliability, compatibility, and security.
- Continue regression testing on every release (the flow, runtime and simulation suites pass on the current tree) to ensure the consistency and reliability of the application's learning and assessment processes.
- Conduct regular maintenance and testing of the teacher dashboard to ensure the proper management of classes, student rosters, classroom sessions, and assessment results.
- Perform additional regression testing to ensure that future system updates do not affect existing features, student identity, and saved learning progress.
- Configure and deploy the canonical Cloudflare Worker + D1 backend for classroom implementation, with the Python backend retained as a local prototype and test mirror.
- Expand the learning materials, key terms, and quiz questions to provide students with more opportunities to practice and understand physics concepts.

# REFERENCES

Godot Engine. (n.d.). Godot Engine documentation. https://docs.godotengine.org

SQLite. (n.d.). SQLite documentation. https://www.sqlite.org/docs.html

Repository documentation (added for the published version): README.md (architecture, offline-first behaviour, synchronization and pilot APK), docs/SYSTEM_ARCHITECTURE.md, docs/PILOT_READINESS.md, docs/TESTING_GUIDE.md and docs/BUILD_AND_EXPORT_GUIDE.md in the same repository.
