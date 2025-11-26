;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Modelo Dispensadores UNAL - M(t)/G/c
;; VERSIÓN CON MÚLTIPLES SERVIDORES Y TIPOS DE AGUA
;; 1 tick = 1 SEGUNDO
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

globals [
  tick-time
  lambda_base
  factor_hora
  peaks_gauss
  bulks_by_time
  alpha T0
  D_by_day
  warmup_seconds
  collect_metrics
  current_replica
  output_file

  ;; Métricas
  waits_collected
  arrivals_count
  queue_lengths
  is_warmup_phase

  ;; Variables para gráfico por horas
  arrivals_by_hour
  queue_by_hour
  hora_actual

  ;; Métricas por tipo de agua
  arrivals_fria
  arrivals_ambiente
  waits_fria
  waits_ambiente
]

turtles-own [
  arrival-time
  service-time
  start-service-time
  waiting-time
  state           ;; "en-fila", "siendo-atendido", "atendido"
  tipo-agua       ;; "fria" o "ambiente"
  servidor-asignado  ;; qué servidor lo está atendiendo (1, 2, etc.)
]

;; -------------------------
;; SETUP
;; -------------------------
to setup
  clear-all
  set tick-time 0

  ;; PARÁMETROS CALIBRADOS
  set lambda_base 0.0133

  set factor_hora [
    0 0 0 0 0 0 0
    1.0 1.0 1.0 1.0 1.0
    1.0 1.0
    1.0 1.0 1.0 1.0 1.0 1.0 1.0
    0 0 0 0
  ]

  set peaks_gauss [[48600 1.4 1800]]

  set bulks_by_time [
    [32400 20]    ;; 9am
    [39600 20]    ;; 11am
    [46800 20]    ;; 1pm
    [57600 20]    ;; 4pm
    [64800 20]    ;; 6pm
    [72000 20]    ;; 8pm
  ]

  set alpha 0.02
  set T0 14
  set D_by_day [1.0 1.0 1.0 1.0 0.8 0.5 0.3]
  set warmup_seconds 3600
  set collect_metrics true
  set current_replica 0
  set output_file "results_sim.csv"

  ;; Inicializar colectores
  set waits_collected []
  set arrivals_count 0
  set queue_lengths []
  set is_warmup_phase true
  set arrivals_by_hour n-values 14 [0]
  set queue_by_hour n-values 14 [0]
  set hora_actual 7

  ;; Métricas por tipo
  set arrivals_fria 0
  set arrivals_ambiente 0
  set waits_fria []
  set waits_ambiente []

  reset-ticks
end

;;-------------------------
;; GO (1 tick = 1 segundo)
;; -------------------------
to go
  set tick-time ticks

  if is_warmup_phase and ticks >= warmup_seconds [
    set is_warmup_phase false
    set waits_collected []
    set arrivals_count 0
    set queue_lengths []
    set arrivals_by_hour n-values 14 [0]
    set queue_by_hour n-values 14 [0]
    set arrivals_fria 0
    set arrivals_ambiente 0
    set waits_fria []
    set waits_ambiente []
  ]

  generate-arrivals
  process-service

  if not is_warmup_phase and (ticks mod 60 = 0) [
    let current_queue count turtles with [state = "en-fila"]
    set queue_lengths lput current_queue queue_lengths

    let current_hour floor ((ticks mod 86400) / 3600)
    if current_hour >= 7 and current_hour <= 20 [
      let hour_index (current_hour - 7)
      if hour_index >= 0 and hour_index < 14 [
        let current_val item hour_index queue_by_hour
        set queue_by_hour update-list-item queue_by_hour hour_index (current_val + current_queue)
      ]
    ]
  ]

  set hora_actual floor ((ticks mod 86400) / 3600)
  update-plots
  tick

  if ticks >= 86400 [ stop ]
end

;; -------------------------
;; GENERATE ARRIVALS
;; -------------------------
to generate-arrivals
  let second-of-day ticks mod 86400
  let hour floor (second-of-day / 3600)

  if hour < 0 or hour >= length factor_hora [ stop ]
  let fh item hour factor_hora
  if fh = 0 [ stop ]

  let D_day item dia_semana D_by_day
  let temp_factor (1 + alpha * (T - T0))

  let peak-factor 1
  foreach peaks_gauss [ [p] ->
    let tp item 0 p
    let A  item 1 p
    let sigma item 2 p
    set peak-factor peak-factor * (1 + A * exp (- ((second-of-day - tp) ^ 2) / (2 * sigma ^ 2)))
  ]

  let in_bulk false
  let bulk_rate 0
  foreach bulks_by_time [ [bulk_info] ->
    let bulk_second item 0 bulk_info
    let bulk_size item 1 bulk_info
    if second-of-day >= bulk_second and second-of-day < (bulk_second + 300) [
      set in_bulk true
      set bulk_rate (bulk_size / 300.0)
    ]
  ]

  let lambda_t 0
  ifelse in_bulk [
    set lambda_t bulk_rate * temp_factor * D_day
  ] [
    set lambda_t lambda_base * fh * peak-factor * temp_factor * D_day
  ]

  if lambda_t < 0 [ set lambda_t 0 ]

  if lambda_t > 0 [
    let arrivals random-poisson lambda_t
    repeat arrivals [
      create-arrival
    ]
  ]
end
to create-arrival
  create-turtles 1 [
    set shape "person"
    set size 1.5
    set state "en-fila"
    set arrival-time ticks
    set waiting-time 0
    set service-time 0
    set start-service-time 0
    set servidor-asignado 0

    ;; Tipo de agua
    ifelse random-float 100 < prob_agua_fria [
      set tipo-agua "fria"
      set color blue
      set label "F"
    ] [
      set tipo-agua "ambiente"
      set color cyan
      set label "A"
    ]

    ;; POSICIÓN EN LA FILA
    let pos-f count turtles with [state = "en-fila" and tipo-agua = "fria"]
    let pos-a count turtles with [state = "en-fila" and tipo-agua = "ambiente"]

    ifelse tipo-agua = "fria" [
      setxy -10 (8 - pos-f)
    ] [
      setxy 10 (8 - pos-a)
    ]
  ]

  ;; Registrar llegada
  if not is_warmup_phase [
    set arrivals_count arrivals_count + 1

    let h floor ((ticks mod 86400) / 3600)
    if h >= 7 and h <= 20 [
      let idx (h - 7)
      let old item idx arrivals_by_hour
      set arrivals_by_hour update-list-item arrivals_by_hour idx (old + 1)
    ]
  ]
end




;; -------------------------
;; PROCESS SERVICE - MULTISERVIDOR REAL (2 salidas por dispensador)
;; -------------------------
to process-service

  ;; Número de servidores por tipo (c salidas)
  let servidores_fria     num_dispensadores
  let servidores_ambiente num_dispensadores

  ;; Contar ocupados
  let ocupados_fria     count turtles with [state = "siendo-atendido" and tipo-agua = "fria"]
  let ocupados_ambiente count turtles with [state = "siendo-atendido" and tipo-agua = "ambiente"]

  ;; ========================
  ;; ATENDER AGUA FRÍA
  ;; ========================
  while [
    ocupados_fria < servidores_fria and
    any? turtles with [state = "en-fila" and tipo-agua = "fria"]
  ] [

    let cliente min-one-of turtles with [
      state = "en-fila" and tipo-agua = "fria"
    ] [arrival-time]

    ask cliente [
      set state "siendo-atendido"
      set color yellow
      set servidor-asignado (ocupados_fria + 1)
      set size 1.8

      ;; MOVER AL SERVIDOR (lado izquierdo)
      ;; cada servidor está un poco más arriba
      setxy -5 (10 - (servidor-asignado * 2))

      ;; tiempo servicio lognormal
      let mean-service 30
      let sd-service 10
      let sigma-ln sqrt (ln (1 + (sd-service ^ 2) / (mean-service ^ 2)))
      let mu-ln ln (mean-service) - (sigma-ln ^ 2) / 2
      set service-time exp (random-normal mu-ln sigma-ln)

      if service-time < 10 [ set service-time 10 ]
      if service-time > 60 [ set service-time 60 ]
      set start-service-time ticks
    ]

    set ocupados_fria ocupados_fria + 1
  ]

  ;; ========================
  ;; ATENDER AGUA AMBIENTE
  ;; ========================
  while [
    ocupados_ambiente < servidores_ambiente and
    any? turtles with [state = "en-fila" and tipo-agua = "ambiente"]
  ] [

    let cliente min-one-of turtles with [
      state = "en-fila" and tipo-agua = "ambiente"
    ] [arrival-time]

    ask cliente [
      set state "siendo-atendido"
      set color yellow
      set servidor-asignado (ocupados_ambiente + 1)
      set size 1.8

      ;; servidor (lado derecho)
      setxy 5 (10 - (servidor-asignado * 2))

      ;; tiempo servicio
      let mean-service 30
      let sd-service 10
      let sigma-ln sqrt (ln (1 + (sd-service ^ 2) / (mean-service ^ 2)))
      let mu-ln ln (mean-service) - (sigma-ln ^ 2) / 2
      set service-time exp (random-normal mu-ln sigma-ln)

      if service-time < 10 [ set service-time 10 ]
      if service-time > 60 [ set service-time 60 ]
      set start-service-time ticks
    ]

    set ocupados_ambiente ocupados_ambiente + 1
  ]

  ;; ======================
  ;; SALIDAS
  ;; ======================
  ask turtles with [state = "siendo-atendido"] [
    if (ticks - start-service-time) >= service-time [

      set waiting-time (start-service-time - arrival-time)

      ;; Registrar métricas
      if not is_warmup_phase [
        set waits_collected lput waiting-time waits_collected

        if tipo-agua = "fria" [
          set waits_fria lput waiting-time waits_fria
          set arrivals_fria arrivals_fria + 1
        ]
        if tipo-agua = "ambiente" [
          set waits_ambiente lput waiting-time waits_ambiente
          set arrivals_ambiente arrivals_ambiente + 1
        ]
      ]

      set state "atendido"
      set color green
      die
    ]
  ]
end



;; -------------------------
;; FUNCIÓN AUXILIAR
;; -------------------------
to-report update-list-item [lista indice nuevo_valor]
  let nueva_lista []
  let i 0
  foreach lista [ [val] ->
    ifelse i = indice [
      set nueva_lista lput nuevo_valor nueva_lista
    ] [
      set nueva_lista lput val nueva_lista
    ]
    set i i + 1
  ]
  report nueva_lista
end

;; -------------------------
;; REPORTES
;; -------------------------
to-report dia_nombre
  let dias ["Lunes" "Martes" "Miércoles" "Jueves" "Viernes" "Sábado" "Domingo"]
  report item dia_semana dias
end

to-report factor_temperatura
  report precision ((1 + alpha * (T - T0)) * 100) 1
end

to-report avg_wait_time
  ifelse length waits_collected > 0 [
    report precision (mean waits_collected / 60) 2
  ] [
    report 0
  ]
end

to-report current_queue_size
  report count turtles with [state = "en-fila"]
end

to-report utilization_percent
  ifelse ticks > 0 and num_dispensadores > 0 [
    report precision ((arrivals_count * 30) / (ticks * num_dispensadores) * 100) 1
  ] [
    report 0
  ]
end

to-report servidores_ocupados_count
  report count turtles with [state = "siendo-atendido"]
end

;; -------------------------
;; SIMULACIÓN COMPLETA
;; -------------------------
to run-single-day
  setup
  repeat 86400 [ go ]

  print ""
  print "════════════════════════════════════════════════════════════"
  print "         INFORME DE SIMULACIÓN – DISPENSADOR UNAL"
  print "════════════════════════════════════════════════════════════"
  print ""

  print "📌 CONFIGURACIÓN"
  print (word "   Número de dispensadores: " num_dispensadores)
  print (word "   Probabilidad agua fría: " prob_agua_fria "%")
  print (word "   Día simulado: " dia_nombre)
  print (word "   Temperatura ambiente: " T "°C (Factor: " factor_temperatura "%)")
  print "   Horario: 7:00 AM – 8:00 PM (13 horas)"
  print ""

  print "👥 ANÁLISIS DE LLEGADAS"
  print (word "   Total llegadas: " arrivals_count " usuarios")
  print (word "   • Agua fría: " arrivals_fria " (" precision (arrivals_fria / arrivals_count * 100) 1 "%)")
  print (word "   • Agua ambiente: " arrivals_ambiente " (" precision (arrivals_ambiente / arrivals_count * 100) 1 "%)")
  print (word "   Promedio por hora: " precision (arrivals_count / 13) 1 " usuarios/hora")
  print ""

  print "   DISTRIBUCIÓN POR HORA"
  print "   Hora     Llegadas"
  print "   ────────────────────"
  let h 0
  repeat 14 [
    let hh (word (h + 7) ":00")
    let lleg item h arrivals_by_hour
    print (word "   " hh "     " lleg)
    set h h + 1
  ]
  print ""

  print "⏱️  TIEMPOS DE ESPERA EN COLA"
  ifelse length waits_collected > 0 [
    let w_mean precision (mean waits_collected / 60) 2
    let w_max precision (max waits_collected / 60) 2
    print (word "   GENERAL:")
    print (word "   • Espera promedio: " w_mean " min")
    print (word "   • Espera máxima: " w_max " min")

    ;; Desglose por tipo
    if length waits_fria > 0 [
      print (word "   AGUA FRÍA:")
      print (word "   • Espera promedio: " precision (mean waits_fria / 60) 2 " min")
    ]
    if length waits_ambiente > 0 [
      print (word "   AGUA AMBIENTE:")
      print (word "   • Espera promedio: " precision (mean waits_ambiente / 60) 2 " min")
    ]

    let sorted sort waits_collected
    let p50 precision (item (floor (0.50 * length sorted)) sorted / 60) 2
    let p95 precision (item (floor (0.95 * length sorted)) sorted / 60) 2
    print ""
    print "   Percentiles generales:"
    print (word "   • p50 (mediana): " p50 " min")
    print (word "   • p95: " p95 " min")
  ] [
    print "   ⚠️  No hubo datos de espera"
  ]
  print ""

  print "📈 ANÁLISIS DE COLA"
  ifelse length queue_lengths > 0 [
    let q_mean precision (mean queue_lengths) 2
    let q_max max queue_lengths
    print (word "   Cola promedio: " q_mean " usuarios")
    print (word "   Cola máxima: " q_max " usuarios")
  ] [
    print "   Sin datos de cola"
  ]
  print ""

  print "⚙️  DESEMPEÑO DEL SISTEMA"
  let util precision ((arrivals_count * 30) / (86400 * num_dispensadores) * 100) 1
  print (word "   Utilización: " util "% (por dispensador)")

  if num_dispensadores > 1 [
    print (word "   Capacidad total: " num_dispensadores " dispensadores en paralelo")
  ]

  if util > 85 [
    print "   ⚠️  ALTA utilización – Riesgo de saturación"
  ]
  if util > 60 and util <= 85 [
    print "   ✓ Utilización estable"
  ]
  if util <= 60 [
    print "   ℹ️  Utilización baja – Capacidad ociosa"
  ]
  print ""

  print "⏰ HORA DE MAYOR DEMANDA"
  let peak_arr max arrivals_by_hour
  let peak_idx position peak_arr arrivals_by_hour
  print (word "   Hora pico: " (peak_idx + 7) ":00 con " peak_arr " usuarios")
  print ""

  print "💡 RECOMENDACIONES"

  if num_dispensadores = 1 and (mean waits_collected / 60) > 3 [
    print "   • Tiempo de espera alto → considerar 2do dispensador"
  ]

  if num_dispensadores > 1 and util < 30 [
    print "   • Baja utilización con múltiples dispensadores"
    print "     → posible sobredimensionamiento"
  ]

  if max queue_lengths > (15 * num_dispensadores) [
    print "   • Colas largas en horas pico"
  ]

  if arrivals_fria > 0 and arrivals_ambiente > 0 [
    let ratio precision (arrivals_fria / arrivals_ambiente) 2
    print (word "   • Ratio fría/ambiente: " ratio ":1")
    if ratio > 15 and num_dispensadores = 1 [
      print "     → Casi todos usan agua fría, considerar dispensador dedicado"
    ]
  ]

  print ""
  print "════════════════════════════════════════════════════════════"
  print "                     FIN DEL INFORME"
  print "════════════════════════════════════════════════════════════"
end
