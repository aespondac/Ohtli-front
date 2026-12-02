// Casos compartidos del aviso «rutas con IA listas». Los usan las dos implementaciones:
//  - test/itinerary_job_alert_test.dart (OhtliLiveAlerts y notification_text.dart, la app abierta)
//  - functions/test/itinerary_alerts.test.js (functions/itinerary_alerts.js, el servidor)
// Si cambias el criterio o el texto en un lado, cámbialo en el otro y actualiza estos casos.
// El JSON va en la cadena cruda de abajo (functions/test lo extrae de ahí).
const String itineraryJobCasesJson = r'''
[
  {
    "name": "pasa a listo: avisa con cuántas rutas",
    "jobId": "j1",
    "before": {
      "user_id": "ana",
      "status": "processing",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      }
    },
    "after": {
      "user_id": "ana",
      "status": "completed",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      },
      "result": {
        "options": [
          {
            "id": "o0"
          },
          {
            "id": "o1"
          },
          {
            "id": "o2"
          }
        ]
      }
    },
    "expected": {
      "uid": "ana",
      "notifId": "itinerary_j1",
      "type": "itinerary_ready",
      "message": "¡Listo! Tienes 3 rutas con IA para elegir."
    }
  },
  {
    "name": "listo con punto de partida",
    "jobId": "j2",
    "before": {
      "user_id": "ana",
      "status": "processing",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      },
      "origin_name": "Coyoacán"
    },
    "after": {
      "user_id": "ana",
      "status": "completed",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      },
      "origin_name": "Coyoacán",
      "result": {
        "options": [
          {
            "id": "o0"
          },
          {
            "id": "o1"
          }
        ]
      }
    },
    "expected": {
      "uid": "ana",
      "notifId": "itinerary_j2",
      "type": "itinerary_ready",
      "message": "¡Listo! Tienes 2 rutas con IA desde Coyoacán para elegir."
    }
  },
  {
    "name": "listo con lo que pidió (recortado a 40)",
    "jobId": "j3",
    "before": null,
    "after": {
      "user_id": "ana",
      "status": "completed",
      "request": {
        "mood_text": "  Algo   tranquilo con museos de arte moderno y un café bonito al final  "
      },
      "result": {
        "options": [
          {
            "id": "o0"
          },
          {
            "id": "o1"
          },
          {
            "id": "o2"
          }
        ]
      }
    },
    "expected": {
      "uid": "ana",
      "notifId": "itinerary_j3",
      "type": "itinerary_ready",
      "message": "¡Listo! Tienes 3 rutas con IA para «Algo tranquilo con museos de arte moder…» para elegir."
    }
  },
  {
    "name": "falla",
    "jobId": "j4",
    "before": {
      "user_id": "ana",
      "status": "processing",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      }
    },
    "after": {
      "user_id": "ana",
      "status": "failed",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      }
    },
    "expected": {
      "uid": "ana",
      "notifId": "itinerary_j4",
      "type": "itinerary_failed",
      "message": "No pudimos terminar tus rutas con IA. Intenta de nuevo."
    }
  },
  {
    "name": "falla con punto de partida",
    "jobId": "j5",
    "before": {
      "user_id": "ana",
      "status": "processing",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      }
    },
    "after": {
      "user_id": "ana",
      "status": "error",
      "request": {
        "origin_name": "Roma Norte"
      }
    },
    "expected": {
      "uid": "ana",
      "notifId": "itinerary_j5",
      "type": "itinerary_failed",
      "message": "No pudimos terminar tus rutas desde Roma Norte. Intenta de nuevo."
    }
  },
  {
    "name": "ya estaba listo: no repite",
    "jobId": "j6",
    "before": {
      "user_id": "ana",
      "status": "completed",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      },
      "result": {
        "options": [
          {
            "id": "o0"
          },
          {
            "id": "o1"
          },
          {
            "id": "o2"
          }
        ]
      }
    },
    "after": {
      "user_id": "ana",
      "status": "completed",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      },
      "result": {
        "options": [
          {
            "id": "o0"
          },
          {
            "id": "o1"
          },
          {
            "id": "o2"
          }
        ]
      },
      "progress": 1
    },
    "expected": null
  },
  {
    "name": "eligió una ruta: no avisa",
    "jobId": "j7",
    "before": {
      "user_id": "ana",
      "status": "completed",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      },
      "result": {
        "options": [
          {
            "id": "o0"
          },
          {
            "id": "o1"
          },
          {
            "id": "o2"
          }
        ]
      }
    },
    "after": {
      "user_id": "ana",
      "status": "chosen",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      },
      "created_trip_id": "t1",
      "result": {
        "options": [
          {
            "id": "o0"
          },
          {
            "id": "o1"
          },
          {
            "id": "o2"
          }
        ]
      }
    },
    "expected": null
  },
  {
    "name": "sigue procesando: nada",
    "jobId": "j8",
    "before": {
      "user_id": "ana",
      "status": "processing",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      }
    },
    "after": {
      "user_id": "ana",
      "status": "processing",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      },
      "agents": {
        "generador": {
          "status": "running"
        }
      }
    },
    "expected": null
  },
  {
    "name": "plan en grupo: lo avisa el motor",
    "jobId": "j9",
    "before": {
      "user_id": "ana",
      "status": "processing",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      },
      "group_trip_id": "g1"
    },
    "after": {
      "user_id": "ana",
      "status": "completed",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      },
      "group_trip_id": "g1",
      "result": {
        "options": [
          {
            "id": "o0"
          },
          {
            "id": "o1"
          },
          {
            "id": "o2"
          }
        ]
      }
    },
    "expected": null
  },
  {
    "name": "sin persona: nada",
    "jobId": "j10",
    "before": null,
    "after": {
      "status": "completed",
      "result": {
        "options": [
          {
            "id": "o0"
          },
          {
            "id": "o1"
          },
          {
            "id": "o2"
          }
        ]
      }
    },
    "expected": null
  },
  {
    "name": "listo sin opciones no cuenta",
    "jobId": "j11",
    "before": {
      "user_id": "ana",
      "status": "processing",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      }
    },
    "after": {
      "user_id": "ana",
      "status": "completed",
      "request": {
        "origin_name": "Ciudad de México",
        "mood_text": ""
      },
      "result": {
        "options": []
      }
    },
    "expected": null
  }
]

''';
