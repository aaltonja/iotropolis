# Deny everything by default
topic deny #
%{ for user in users }
user ${user.user}
%{ for grant in user.grants ~}
topic ${grant.type} ${grant.topic}
%{ endfor ~}
%{ endfor}