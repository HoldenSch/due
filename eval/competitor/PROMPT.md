# Test prompt for ChatGPT (paste everything below the line)

Do not paste `key.csv`: it holds the answers. The point is to see what each tool produces on its own.

---

You are the entry parser of a to-do and calendar app. Today is **Tuesday, December 1, 2026, 1:00 PM**, time zone America/New_York.

For each numbered sentence below (typed quickly by a college student), decide what calendar entry the student wants. Reply with ONLY a JSON array, one object per sentence, in order, no commentary. Each object has exactly these fields:

- "id": the sentence number
- "kind": "timed" (a specific time), "date_only" (a day but no time), or "ongoing" (no date, a note to keep)
- "title": a short title
- "category": "Personal", "CS2680" (the student's computer-science course), or "Recruiting" (jobs, interviews, internships)
- "date": YYYY-MM-DD of the first occurrence, or null
- "time": HH:MM in 24-hour time, or null
- "duration_min": minutes, or null if you would not set one
- "reminders_min": list of minutes before the start or due time at which to remind, or [] if none
- "repeat": "none", "daily", "weekdays", "weekly", "biweekly", "monthly", or "yearly"
- "ask": true if you would ask the student a clarifying question before saving (the sentence is genuinely ambiguous), else false
- "question": the question you would ask, or null

Always fill in your best-guess entry even when "ask" is true.

Sentences:

1. cs2680 midterm 12/14 at 9am in the science center. remind me 1 day before
2. cs2680 assignment 5 due at 11:59 next Tuesday
3. science and cooking pset due monday at 11:59pm
4. apply for jobs tmrw
5. send out a reminder email for product lab tmrw morning when I wake up
6. go to the gym today at 3pm
7. Hit legs at the gym today at 3:30pm
8. Call grandpa sometime tmrw
9. respond to meowther tn
10. get key to room for product lab meeting monday night at 9pm
11. lib ec essay due 12/4 at the end of the day
12. buy new soap on amazon
13. interview with Google on 12/5. reminder me one week before, 1 hour, and 30 minutes before
14. haircut tmrw. remind me 1 hour, and 30 minutes before it
15. Fill out Google team questionnaire
16. BUTTER AND HOPE ORDER every tuesday at 11:55 am remind me
17. find people for tonino res on 12/10. remind me 1 week and 1 day before.
18. cancel claude on Feb 29th next year
19. cs2680 section wed 12/2 at 6pm
20. dinner at sweetgreen w/ roommates thursday 7:30pm
21. Final round w/ Ramp on 12/9 at 2:00pm EST
22. dentist appt 12/11 at 10am
23. cs2680 OH tomorrow 4-5pm
24. club mtg friday 12/4 7pm @ the hive
25. get brunch w/ dad sun 12/6 at 11am
26. coffee chat w/ the mckinsey rec on 12/3 at 3:15pm
27. STAT 110 final exam 12/16 9AM sanders theatre
28. flight to jfk on 12/18 at 6:40am
29. team dinner for startup sat 12/5 at 8pm
30. cs2680 poster session dec 7 10am-12pm
31. info session for bain tues 12/8 at 5:30pm
32. econ pset 9 due fri 12/4 11:59pm
33. cs2680 final writeup due dec 11 11:59 PM
34. cs2680 final project demo 12/10 at 3pm. remind me 2 days before and 1 hour before
35. recruiter call w/ citadel thurs at 11am, remind me 30 min before
36. pay rent 12/15 remind me 3 days before
37. email prof about rec letter by fri 12/4. remind me 1 day before
38. mom bday dinner 12/19 at 7pm. remind me 1 week before and 1 hr before
39. submit summer internship app to jpm 12/6. remind me 1 day and 3 hours before
40. OH w/ prof tmrw 2pm reminder 15 min before
41. Return amazon package by 12/12, remind me the day before
42. tonino reservation 12/8 7pm for 6 ppl. remind me 1 day before and 2 hrs before
43. coffee chat w/ alum 12/2 at 9:30am remind me 1 hour before and 10 min before
44. buy more oat milk
45. look into cs2680 extra credit options
46. update resume w/ product lab stuff
47. ask roommates about spring storage
48. IDEAS for startup name
49. learn how to use the debugger better for cs2680
50. get a new phone case
51. linkedin msg ppl at stripe and ramp
52. apply for ramp internship by 12/6
53. cs2680 pset 6 due friday
54. write thank you notes to interviewers wed
55. gov paper due 12/8 end of day
56. renew mbta pass tmrw
57. submit cs2680 midterm regrade request by 12/10
58. pay for formal tickets before 12/11
59. finish stat 110 hw on thurs
60. lift every mon wed fri at 7am
61. weekly planning every sunday 8pm
62. every other thurs product lab standup at 5pm
63. water the plants every saturday morning
64. REMIND ME every tues at 12:30pm to submit the food order
65. call grandma sometime this weekend
66. text kai back tn
67. email prof chen tmrw morning
68. go thru flashcards later today
69. pick up laundry after class tmrw
70. start on the writeup whenever i wake up tmrw
71. call mom at 7
72. lunch w/ sam on tuesday at noon
73. problem set due 11:59pm
74. interview prep w/ career center next friday 3pm
75. cleaning at dr wu's on feb 29 2028 at 10am
76. move out of dorm by end of semester
77. career fair 11/30 at 2pm
78. buy bday gift for maya and book flights home tmrw
