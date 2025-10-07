COL OPNAME FORMAT A20
COL MESSAGE FORMAT A80
COL FALTA FORMAT A20
COL TOTAL FORMAT A20 
col TARGET format a40
break   on report
compute sum of Total on report
compute sum of Falta on report
select START_TIME     ,inst_id, sid, username
,      trunc((sofar/totalwork)*100, 2) "%_complete"
,      opname
,      lpad(trim(to_char(floor((time_remaining)/(3600)), 900)) ||':'|| trim(to_char(floor((((time_remaining)) - (floor(((time_remaining))/(3600))*3600))/60), 900)) ||':'||trim(to_char(mod((((time_remaining)) - (floor(((time_remaining))/(3600))*3600)),60), 900)), 10, ' ') "Falta"
,      lpad(trim(to_char(floor((elapsed_seconds)/(3600)), 900)) ||':'|| trim(to_char(floor((((elapsed_seconds)) - (floor(((elapsed_seconds))/(3600))*3600))/60), 900)) ||':'||trim(to_char(mod((((elapsed_seconds)) - (floor(((elapsed_seconds))/(3600))*3600)),60), 900)), 10, ' ') "Executado"
,      lpad(trim(to_char(floor((time_remaining+elapsed_seconds)/(3600)), 900)) ||':'|| trim(to_char(floor((((time_remaining+elapsed_seconds)) - (floor(((time_remaining+elapsed_seconds))/(3600))*3600))/60), 900)) ||':'||trim(to_char(mod((((time_remaining+elapsed_seconds)) - (floor(((time_remaining+elapsed_seconds))/(3600))*3600)),60), 900)), 10, ' ') "Total"
,      target
,      message
from   gv$session_longops
where  (sofar/totalwork)*100 <> 100
 -- and username ='BKPACN'
and    totalwork <> 0
order  by 4 desc
/  