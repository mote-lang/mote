Each line of the input is one command about a queue of waiting people. Names have only small letters, and priorities are whole numbers from -1000 to 1000. There are no empty lines and at most 2000 commands, but the input can be completely empty.

- `add NAME P` puts a person with priority P into the queue. If the name is waiting already, print `refused`, and nothing changes.
- `change NAME P` gives a waiting person the new priority P. The person keeps the time of joining. If the name is not waiting, print `refused`.
- `leave NAME` takes a person out of the queue. If the name is not waiting, print `refused`.
- `next` takes out the person with the highest priority, and prints the name. Among equal priorities, it is the person who joined first. If nobody is waiting, print `nobody`.

A person who was taken out can be added again, and then joins at that later time. Commands that succeed print nothing, except `next`.

After all commands, print `waiting K`, where K is the number of people who are still waiting.
