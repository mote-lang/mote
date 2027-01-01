The first line of the input has the names of all jobs, separated by one space. There are 1 to 100 jobs with different names of small letters. Each further line has two of these names, `A B`, which means that job A must be finished before job B can start. The same line can appear several times, and A and B can be the same job, which can then never start.

Do the jobs one after the other. At each step, take the job that comes first in alphabetical order among all that are not done yet and can start.

Print `order:` followed by the jobs in the order in which they are done, each with one space in front. If some jobs can never start, print a second line with `never:` followed by these jobs in alphabetical order, each with one space in front.
