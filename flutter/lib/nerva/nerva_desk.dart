// NERVA DESK: soporte remoto para los talleres Nerva, contra la central propia (desk.devwdg.com).
// - Taller: ve a cada técnico (nombre, país y estado) y le pide asistencia al que elige.
// - Técnico (con su clave cargada): estado Disponible/Ocupado, SUS pedidos y los equipos (agenda de talleres).
// - Autorización: un taller solo usa el servicio si un técnico lo autorizó (lo agendó con su nombre). Mientras no,
//   ve «Equipo pendiente de autorización» con su ID. Conectarse a otro equipo es solo para técnicos (connect()).
// - Chat de la sesión: cada lado traduce lo que RECIBE al idioma de su Windows (es/it/fr/en), vía la central.
// - Chat sin conexión (taller ↔ soporte y equipo de técnicos): nerva_chat.dart.
// - Actualizaciones con el botón Actualizar del panel: nerva_update.dart.
// Toda la interfaz (taller y técnico) sigue el idioma de la PC.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform;
import 'dart:typed_data';

import 'package:flutter/services.dart' show SystemSound, SystemSoundType;
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import '../common.dart' show gFFI, showToast, mainGetBoolOption, start_service;
import '../consts.dart';
import '../models/platform_model.dart';
// Cliente HTTP de RustDesk: respeta el proxy configurado en el programa (talleres con proxy).
import '../utils/http_service.dart' as http;
import 'nerva_llamada.dart';
import 'nerva_recorte.dart';

const String kNervaCentral = 'https://desk.devwdg.com';
// Identifica al programa ante la central. No es secreta (va dentro del ejecutable): todo lo que
// cuesta plata o molesta (avisos, traducción) está limitado del lado de la central.
const String kNervaClaveApp = 'ytQ7VeWBO7NMvCiTlqs8-fKmSCTLplHE9EV9SmThcVY';
const String kNervaOptTecnico = 'nerva-tecnico';
const String kNervaOptEstado = 'nerva-tecnico-estado';
const String kNervaOriginal = 'nerva-original';
// Último intento de volver a activar el servicio de Windows (milisegundos), para no insistir.
const String kNervaOptServicio = 'nerva-servicio-intento';
const String kNervaCodigoFuente = 'https://github.com/wgonzalez87/nervadesk';
const String kNervaLicencia = '$kNervaCentral/licencia';

const List<String> kNervaIdiomas = ['es', 'it', 'fr', 'en'];
const Map<String, String> kNervaNombreIdioma = {
  'es': 'Español',
  'it': 'Italiano',
  'fr': 'Français',
  'en': 'English',
};

/// Idioma de esta PC: el elegido en el programa o, si no, el de Windows. Fuera de es/it/fr/en, inglés.
String nervaIdioma() {
  var l = '';
  try {
    l = bind.mainGetLocalOption(key: kCommConfKeyLang);
  } catch (_) {}
  if (l.isEmpty || l == 'default') l = Platform.localeName;
  l = l.toLowerCase();
  if (l.length > 2) l = l.substring(0, 2);
  return kNervaIdiomas.contains(l) ? l : 'en';
}

const Map<String, Map<String, String>> _textos = {
  'codigo_fuente': {
    'es': 'Licencia y código fuente',
    'it': 'Licenza e codice sorgente',
    'fr': 'Licence et code source',
    'en': 'License and source code'
  },
  'titulo': {
    'es': 'Soporte Nerva',
    'it': 'Assistenza Nerva',
    'fr': 'Support Nerva',
    'en': 'Nerva Support'
  },
  'disponible': {
    'es': 'Técnico disponible',
    'it': 'Tecnico disponibile',
    'fr': 'Technicien disponible',
    'en': 'Technician available'
  },
  'ocupado': {
    'es': 'Técnico ocupado',
    'it': 'Tecnico occupato',
    'fr': 'Technicien occupé',
    'en': 'Technician busy'
  },
  'fuera': {
    'es': 'Soporte fuera de línea',
    'it': 'Assistenza non in linea',
    'fr': 'Support hors ligne',
    'en': 'Support offline'
  },
  'sincentral': {
    'es': 'Sin conexión con el soporte',
    'it': 'Nessuna connessione all\'assistenza',
    'fr': 'Pas de connexion au support',
    'en': 'No connection to support'
  },
  'cargando': {
    'es': 'Consultando…',
    'it': 'Verifica in corso…',
    'fr': 'Vérification…',
    'en': 'Checking…'
  },
  'solicitar': {
    'es': 'Solicitar asistencia',
    'it': 'Richiedi assistenza',
    'fr': 'Demander de l\'assistance',
    'en': 'Request assistance'
  },
  'confirmarPedido': {
    'es': '¿Desea solicitar asistencia al técnico?',
    'it': 'Vuole richiedere l\'assistenza del tecnico?',
    'fr': 'Voulez-vous demander l\'assistance du technicien ?',
    'en': 'Do you want to request assistance from the technician?'
  },
  'confirmar': {
    'es': 'Confirmar',
    'it': 'Conferma',
    'fr': 'Confirmer',
    'en': 'Confirm'
  },
  'cancelar': {
    'es': 'Cancelar',
    'it': 'Annulla',
    'fr': 'Annuler',
    'en': 'Cancel'
  },
  'enviado': {
    'es': 'Pedido enviado. El técnico recibió el aviso.',
    'it': 'Richiesta inviata. Il tecnico ha ricevuto l\'avviso.',
    'fr': 'Demande envoyée. Le technicien a été prévenu.',
    'en': 'Request sent. The technician has been notified.'
  },
  'visto': {
    'es': 'El técnico vio su pedido.',
    'it': 'Il tecnico ha visto la richiesta.',
    'fr': 'Le technicien a vu votre demande.',
    'en': 'The technician has seen your request.'
  },
  'conectando': {
    'es': 'El técnico se está conectando. Acepte la conexión.',
    'it': 'Il tecnico si sta collegando. Accetti la connessione.',
    'fr': 'Le technicien se connecte. Acceptez la connexion.',
    'en': 'The technician is connecting. Please accept the connection.'
  },
  'atendido': {
    'es': 'Asistencia finalizada.',
    'it': 'Assistenza conclusa.',
    'fr': 'Assistance terminée.',
    'en': 'Assistance completed.'
  },
  'errorEnvio': {
    'es': 'No se pudo enviar el pedido. Pruebe de nuevo.',
    'it': 'Impossibile inviare la richiesta. Riprovi.',
    'fr': 'Impossible d\'envoyer la demande. Réessayez.',
    'en': 'The request could not be sent. Please try again.'
  },
  'limite': {
    'es': 'Ya envió varios pedidos. Espere la respuesta del técnico.',
    'it': 'Ha già inviato diverse richieste. Attenda la risposta del tecnico.',
    'fr':
        'Vous avez déjà envoyé plusieurs demandes. Attendez la réponse du technicien.',
    'en':
        'You have already sent several requests. Please wait for the technician.'
  },
  'traducido': {
    'es': 'Original',
    'it': 'Originale',
    'fr': 'Original',
    'en': 'Original'
  },
  // ---- chat (taller) ----
  'chatTitulo': {
    'es': 'Chat con el soporte Nerva',
    'it': 'Chat con l\'assistenza Nerva',
    'fr': 'Discussion avec le support Nerva',
    'en': 'Chat with Nerva Support'
  },
  'chatAyuda': {
    'es':
        'Escriba aquí su consulta. Puede adjuntar fotos, videos y archivos con el clip o arrastrándolos a esta ventana.',
    'it':
        'Scriva qui la sua domanda. Può allegare foto, video e file con la graffetta o trascinandoli in questa finestra.',
    'fr':
        'Écrivez votre question ici. Vous pouvez joindre des photos, des vidéos et des fichiers avec le trombone ou en les faisant glisser dans cette fenêtre.',
    'en':
        'Type your question here. You can attach photos, videos and files with the paperclip or by dragging them into this window.'
  },
  'chatNoHabilitado': {
    'es':
        'El chat no está disponible en este equipo. Pida al técnico que restablezca el acceso de este ID.',
    'it':
        'La chat non è disponibile su questo computer. Chieda al tecnico di ripristinare l\'accesso di questo ID.',
    'fr':
        'La discussion n\'est pas disponible sur cet ordinateur. Demandez au technicien de rétablir l\'accès de cet ID.',
    'en':
        'Chat is not available on this computer. Ask the technician to reset access for this ID.'
  },
  'escribir': {
    'es': 'Escriba un mensaje',
    'it': 'Scriva un messaggio',
    'fr': 'Écrivez un message',
    'en': 'Type a message'
  },
  'enviar': {'es': 'Enviar', 'it': 'Invia', 'fr': 'Envoyer', 'en': 'Send'},
  'adjuntar': {
    'es': 'Adjuntar archivo',
    'it': 'Allega file',
    'fr': 'Joindre un fichier',
    'en': 'Attach file'
  },
  'subiendo': {
    'es': 'Enviando',
    'it': 'Invio di',
    'fr': 'Envoi de',
    'en': 'Sending'
  },
  'nuevoMensaje': {
    'es': 'Nuevo mensaje del soporte Nerva',
    'it': 'Nuovo messaggio dall\'assistenza Nerva',
    'fr': 'Nouveau message du support Nerva',
    'en': 'New message from Nerva Support'
  },
  'muyGrande': {
    'es': 'supera los 95 MB y no se puede enviar.',
    'it': 'supera i 95 MB e non può essere inviato.',
    'fr': 'dépasse 95 Mo et ne peut pas être envoyé.',
    'en': 'is larger than 95 MB and cannot be sent.'
  },
  'noEnviado': {
    'es': 'No se pudo enviar.',
    'it': 'Invio non riuscito.',
    'fr': 'Échec de l\'envoi.',
    'en': 'Could not be sent.'
  },
  'noDescargado': {
    'es': 'No se pudo descargar el archivo.',
    'it': 'Impossibile scaricare il file.',
    'fr': 'Impossible de télécharger le fichier.',
    'en': 'The file could not be downloaded.'
  },
  'descargar': {
    'es': 'Descargar',
    'it': 'Scarica',
    'fr': 'Télécharger',
    'en': 'Download'
  },
  'descargando': {
    'es': 'Descargando…',
    'it': 'Download in corso…',
    'fr': 'Téléchargement…',
    'en': 'Downloading…'
  },
  'guardadoEn': {
    'es': 'Guardado:',
    'it': 'Salvato:',
    'fr': 'Enregistré :',
    'en': 'Saved:'
  },
  'g_chipNueva': {'es': 'Nueva', 'it': 'Nuova', 'fr': 'Nouvelle', 'en': 'New'},
  'g_cantidad': {
    'es': 'garantías',
    'it': 'garanzie',
    'fr': 'garanties',
    'en': 'warranty claims'
  },
  'guardadoDescargas': {
    'es': 'Guardado en Descargas\\NervaDesk.',
    'it': 'Salvato in Download\\NervaDesk.',
    'fr': 'Enregistré dans Téléchargements\\NervaDesk.',
    'en': 'Saved to Downloads\\NervaDesk.'
  },
  'hoy': {'es': 'Hoy', 'it': 'Oggi', 'fr': 'Aujourd\'hui', 'en': 'Today'},
  'ayer': {'es': 'Ayer', 'it': 'Ieri', 'fr': 'Hier', 'en': 'Yesterday'},
  'traduciendo': {
    'es': 'Traduciendo…',
    'it': 'Traduzione…',
    'fr': 'Traduction…',
    'en': 'Translating…'
  },
  'verOriginal': {
    'es': 'Ver original',
    'it': 'Vedi originale',
    'fr': 'Voir l\'original',
    'en': 'Show original'
  },
  // ---- un técnico (el taller elige a quién pedirle asistencia o escribirle) ----
  'eDisponible': {
    'es': 'Disponible',
    'it': 'Disponibile',
    'fr': 'Disponible',
    'en': 'Available'
  },
  'eOcupado': {'es': 'Ocupado', 'it': 'Occupato', 'fr': 'Occupé', 'en': 'Busy'},
  'eFuera': {
    'es': 'Fuera de línea',
    'it': 'Non in linea',
    'fr': 'Hors ligne',
    'en': 'Offline'
  },
  'confirmarPedidoA': {
    'es': '¿Desea solicitar asistencia a {n}?',
    'it': 'Vuole richiedere l\'assistenza di {n}?',
    'fr': 'Voulez-vous demander l\'assistance de {n} ?',
    'en': 'Do you want to request assistance from {n}?'
  },
  'fueraTec': {
    'es': '{n} no está en línea.',
    'it': '{n} non è in linea.',
    'fr': '{n} n\'est pas en ligne.',
    'en': '{n} is not online.'
  },
  'chatCon': {
    'es': 'Chat con {n}',
    'it': 'Chat con {n}',
    'fr': 'Discussion avec {n}',
    'en': 'Chat with {n}'
  },
  'nuevoMensajeDe': {
    'es': 'Nuevo mensaje de {n}',
    'it': 'Nuovo messaggio da {n}',
    'fr': 'Nouveau message de {n}',
    'en': 'New message from {n}'
  },
  // ---- técnico ----
  't_titulo': {
    'es': 'Soporte Nerva · técnico',
    'it': 'Assistenza Nerva · tecnico',
    'fr': 'Support Nerva · technicien',
    'en': 'Nerva Support · technician'
  },
  't_acceso': {
    'es': 'Acceso técnico',
    'it': 'Accesso tecnico',
    'fr': 'Accès technicien',
    'en': 'Technician access'
  },
  't_clave': {
    'es': 'Clave de técnico',
    'it': 'Chiave del tecnico',
    'fr': 'Clé du technicien',
    'en': 'Technician key'
  },
  't_entrar': {'es': 'Entrar', 'it': 'Accedi', 'fr': 'Entrer', 'en': 'Sign in'},
  't_faltaClave': {
    'es': 'Falta la clave',
    'it': 'Manca la chiave',
    'fr': 'Clé manquante',
    'en': 'Key missing'
  },
  't_claveIncorrecta': {
    'es': 'Clave incorrecta',
    'it': 'Chiave errata',
    'fr': 'Clé incorrecte',
    'en': 'Wrong key'
  },
  't_centralError': {
    'es': 'La central respondió {n}',
    'it': 'Il server ha risposto {n}',
    'fr': 'Le serveur a répondu {n}',
    'en': 'The server answered {n}'
  },
  't_sinCentral': {
    'es': 'Sin conexión con la central',
    'it': 'Nessuna connessione al server',
    'fr': 'Pas de connexion au serveur',
    'en': 'No connection to the server'
  },
  't_claveMala': {
    'es': 'La central rechazó la clave',
    'it': 'Il server ha rifiutato la chiave',
    'fr': 'Le serveur a refusé la clé',
    'en': 'The server rejected the key'
  },
  't_conectando': {
    'es': 'Conectando…',
    'it': 'Connessione…',
    'fr': 'Connexion…',
    'en': 'Connecting…'
  },
  't_ocupadoConexion': {
    'es': 'ocupado (estás conectado a un equipo)',
    'it': 'occupato (sei collegato a un computer)',
    'fr': 'occupé (vous êtes connecté à un poste)',
    'en': 'busy (you are connected to a computer)'
  },
  't_teVen': {
    'es': 'Los talleres te ven: ',
    'it': 'Le officine ti vedono: ',
    'fr': 'Les ateliers vous voient : ',
    'en': 'Workshops see you as: '
  },
  't_disponible': {
    'es': 'Disponible',
    'it': 'Disponibile',
    'fr': 'Disponible',
    'en': 'Available'
  },
  't_ocupado': {'es': 'Ocupado', 'it': 'Occupato', 'fr': 'Occupé', 'en': 'Busy'},
  't_fuera': {
    'es': 'fuera de línea',
    'it': 'non in linea',
    'fr': 'hors ligne',
    'en': 'offline'
  },
  't_desconectado': {
    'es': 'Fuera de línea',
    'it': 'Non in linea',
    'fr': 'Hors ligne',
    'en': 'Offline'
  },
  't_enLinea': {
    'es': 'en línea',
    'it': 'in linea',
    'fr': 'en ligne',
    'en': 'online'
  },
  't_agenda': {
    'es': 'Equipos',
    'it': 'Dispositivi',
    'fr': 'Appareils',
    'en': 'Devices'
  },
  't_agendaBoton': {
    'es': 'Equipos',
    'it': 'Dispositivi',
    'fr': 'Appareils',
    'en': 'Devices'
  },
  't_chatCelular': {
    'es': 'Chat del equipo en tu celular',
    'it': 'Chat del team sul tuo telefono',
    'fr': 'Discussion de l’équipe sur votre téléphone',
    'en': 'Team chat on your phone'
  },
  't_salir': {
    'es': 'Salir del modo técnico',
    'it': 'Esci dalla modalità tecnico',
    'fr': 'Quitter le mode technicien',
    'en': 'Leave technician mode'
  },
  't_pedidos': {
    'es': 'Pedidos',
    'it': 'Richieste',
    'fr': 'Demandes',
    'en': 'Requests'
  },
  't_pedidosTitulo': {
    'es': 'Pedidos de asistencia',
    'it': 'Richieste di assistenza',
    'fr': 'Demandes d\'assistance',
    'en': 'Assistance requests'
  },
  't_sinPedidos': {
    'es': 'No hay pedidos en los últimos 7 días.',
    'it': 'Nessuna richiesta negli ultimi 7 giorni.',
    'fr': 'Aucune demande ces 7 derniers jours.',
    'en': 'No requests in the last 7 days.'
  },
  't_cerrar': {'es': 'Cerrar', 'it': 'Chiudi', 'fr': 'Fermer', 'en': 'Close'},
  't_sinAgendar': {
    'es': 'Sin autorizar',
    'it': 'Non autorizzato',
    'fr': 'Non autorisé',
    'en': 'Not authorized'
  },
  't_agendar': {
    'es': 'Autorizar',
    'it': 'Autorizza',
    'fr': 'Autoriser',
    'en': 'Authorize'
  },
  't_pideAsistencia': {
    'es': 'Pide asistencia',
    'it': 'Chiede assistenza',
    'fr': 'Demande de l\'assistance',
    'en': 'Requests assistance'
  },
  't_marcarAtendido': {
    'es': 'Marcar atendido',
    'it': 'Segna come gestita',
    'fr': 'Marquer comme traitée',
    'en': 'Mark as handled'
  },
  't_conectar': {
    'es': 'Conectar',
    'it': 'Connetti',
    'fr': 'Connecter',
    'en': 'Connect'
  },
  't_pNuevo': {'es': 'Nuevo', 'it': 'Nuova', 'fr': 'Nouvelle', 'en': 'New'},
  't_pVisto': {'es': 'Visto', 'it': 'Vista', 'fr': 'Vue', 'en': 'Seen'},
  't_pConectando': {
    'es': 'Conectando',
    'it': 'In connessione',
    'fr': 'Connexion',
    'en': 'Connecting'
  },
  't_pAtendido': {
    'es': 'Atendido',
    'it': 'Gestita',
    'fr': 'Traitée',
    'en': 'Handled'
  },
  't_recien': {
    'es': 'recién',
    'it': 'adesso',
    'fr': 'à l\'instant',
    'en': 'just now'
  },
  't_haceMin': {
    'es': 'hace {n} min',
    'it': '{n} min fa',
    'fr': 'il y a {n} min',
    'en': '{n} min ago'
  },
  't_haceH': {
    'es': 'hace {n} h',
    'it': '{n} h fa',
    'fr': 'il y a {n} h',
    'en': '{n} h ago'
  },
  't_haceD': {
    'es': 'hace {n} d',
    'it': '{n} g fa',
    'fr': 'il y a {n} j',
    'en': '{n} d ago'
  },
  't_sinTalleres': {
    'es': 'Todavía no hay equipos autorizados.',
    'it': 'Nessun computer autorizzato.',
    'fr': 'Aucun ordinateur autorisé pour l’instant.',
    'en': 'No authorized computers yet.'
  },
  't_editar': {
    'es': 'Editar',
    'it': 'Modifica',
    'fr': 'Modifier',
    'en': 'Edit'
  },
  't_equiposSinAgendar': {
    'es': 'Pendientes de autorización',
    'it': 'In attesa di autorizzazione',
    'fr': 'En attente d’autorisation',
    'en': 'Pending authorization'
  },
  't_visto': {'es': 'Visto', 'it': 'Visto', 'fr': 'Vu', 'en': 'Seen'},
  't_agregar': {
    'es': 'Autorizar un ID',
    'it': 'Autorizza un ID',
    'fr': 'Autoriser un ID',
    'en': 'Authorize an ID'
  },
  't_idMal': {
    'es': 'El ID tiene que ser el número que muestra NervaDesk',
    'it': 'L\'ID deve essere il numero mostrato da NervaDesk',
    'fr': 'L\'ID doit être le numéro affiché par NervaDesk',
    'en': 'The ID must be the number shown by NervaDesk'
  },
  't_faltaNombre': {
    'es': 'Falta el nombre del taller',
    'it': 'Manca il nome dell\'officina',
    'fr': 'Il manque le nom de l\'atelier',
    'en': 'Workshop name missing'
  },
  't_noGuardo': {
    'es': 'La central no lo guardó. Probá de nuevo.',
    'it': 'Il server non l\'ha salvato. Riprova.',
    'fr': 'Le serveur ne l\'a pas enregistré. Réessayez.',
    'en': 'The server did not save it. Try again.'
  },
  't_editarTaller': {
    'es': 'Editar taller',
    'it': 'Modifica officina',
    'fr': 'Modifier l\'atelier',
    'en': 'Edit workshop'
  },
  't_agendarTaller': {
    'es': 'Agendar taller',
    'it': 'Aggiungi officina',
    'fr': 'Ajouter un atelier',
    'en': 'Add workshop'
  },
  't_idNerva': {
    'es': 'ID de NervaDesk',
    'it': 'ID NervaDesk',
    'fr': 'ID NervaDesk',
    'en': 'NervaDesk ID'
  },
  't_taller': {
    'es': 'Taller',
    'it': 'Officina',
    'fr': 'Atelier',
    'en': 'Workshop'
  },
  't_pais': {'es': 'País', 'it': 'Paese', 'fr': 'Pays', 'en': 'Country'},
  't_idiomaTaller': {
    'es': 'Idioma del taller',
    'it': 'Lingua dell\'officina',
    'fr': 'Langue de l\'atelier',
    'en': 'Workshop language'
  },
  't_segunWindows': {
    'es': 'Según su Windows',
    'it': 'Secondo il suo Windows',
    'fr': 'Selon son Windows',
    'en': 'Same as its Windows'
  },
  't_borrar': {
    'es': 'Borrar',
    'it': 'Elimina',
    'fr': 'Supprimer',
    'en': 'Delete'
  },
  't_guardar': {
    'es': 'Guardar',
    'it': 'Salva',
    'fr': 'Enregistrer',
    'en': 'Save'
  },
  // ---- chat (técnico) ----
  't_elegir': {
    'es': 'Elegí una conversación',
    'it': 'Scegli una conversazione',
    'fr': 'Choisissez une conversation',
    'en': 'Choose a conversation'
  },
  't_nueva': {
    'es': 'Nueva conversación',
    'it': 'Nuova conversazione',
    'fr': 'Nouvelle conversation',
    'en': 'New conversation'
  },
  't_privado': {
    'es': 'Mensaje privado a ',
    'it': 'Messaggio privato a ',
    'fr': 'Message privé à ',
    'en': 'Private message to '
  },
  't_canalNuevo': {
    'es': 'Canal nuevo',
    'it': 'Nuovo canale',
    'fr': 'Nouveau canal',
    'en': 'New channel'
  },
  't_nombreCanal': {
    'es': 'Nombre del canal',
    'it': 'Nome del canale',
    'fr': 'Nom du canal',
    'en': 'Channel name'
  },
  't_chatTaller': {
    'es': 'Chat con un taller',
    'it': 'Chat con un\'officina',
    'fr': 'Discussion avec un atelier',
    'en': 'Chat with a workshop'
  },
  't_abrir': {'es': 'Abrir', 'it': 'Apri', 'fr': 'Ouvrir', 'en': 'Open'},
  't_equipo': {'es': 'Equipo', 'it': 'Squadra', 'fr': 'Équipe', 'en': 'Team'},
  't_talleres': {
    'es': 'Talleres',
    'it': 'Officine',
    'fr': 'Ateliers',
    'en': 'Workshops'
  },
  't_sinConvTalleres': {
    'es': 'Todavía no hay conversaciones con talleres.',
    'it': 'Ancora nessuna conversazione con le officine.',
    'fr': 'Pas encore de discussion avec les ateliers.',
    'en': 'No workshop conversations yet.'
  },
  't_restablecer': {
    'es': 'Restablecer el acceso al chat',
    'it': 'Ripristina l\'accesso alla chat',
    'fr': 'Rétablir l\'accès à la discussion',
    'en': 'Reset chat access'
  },
  't_restablecido': {
    'es': 'Listo. El chat del taller se vuelve a habilitar solo en unos minutos.',
    'it': 'Fatto. La chat dell\'officina si riattiva da sola tra pochi minuti.',
    'fr':
        'C\'est fait. La discussion de l\'atelier se réactive toute seule dans quelques minutes.',
    'en': 'Done. The workshop chat re-enables itself in a few minutes.'
  },
  't_corregirVin': {
    'es': 'Corregir VIN',
    'it': 'Correggi VIN',
    'fr': 'Corriger le VIN',
    'en': 'Correct VIN'
  },
  't_vinAyuda': {
    'es':
        'Escribí el VIN correcto. La conversación, las fotos y los videos pasan a ese VIN (también la carpeta del Drive) y el taller ve el cambio.',
    'it':
        'Scrivi il VIN corretto. La conversazione, le foto e i video passano a quel VIN (anche la cartella nel Drive) e l’officina vede la modifica.',
    'fr':
        'Saisissez le VIN correct. La conversation, les photos et les vidéos passent à ce VIN (le dossier du Drive aussi) et l’atelier voit le changement.',
    'en':
        'Type the correct VIN. The conversation, photos and videos move to that VIN (the Drive folder too) and the workshop sees the change.'
  },
  't_vinExiste': {
    'es': 'Este taller ya tiene una garantía con ese VIN.',
    'it': 'Questa officina ha già una garanzia con quel VIN.',
    'fr': 'Cet atelier a déjà une garantie avec ce VIN.',
    'en': 'This workshop already has a warranty claim with that VIN.'
  },
  't_vinCorregido': {
    'es': 'VIN corregido.',
    'it': 'VIN corretto.',
    'fr': 'VIN corrigé.',
    'en': 'VIN corrected.'
  },
  't_borrarConv': {
    'es': 'Eliminar conversación',
    'it': 'Elimina conversazione',
    'fr': 'Supprimer la conversation',
    'en': 'Delete conversation'
  },
  't_eliminar': {'es': 'Eliminar', 'it': 'Elimina', 'fr': 'Supprimer', 'en': 'Delete'},
  't_borrarGarTxt': {
    'es':
        'Se borra la conversación de la garantía {vin} para todos, también para el taller. Las fotos y los videos siguen guardados en el Drive.',
    'it':
        'La conversazione della garanzia {vin} viene eliminata per tutti, anche per l’officina. Le foto e i video restano salvati nel Drive.',
    'fr':
        'La conversation de la garantie {vin} est supprimée pour tous, y compris pour l’atelier. Les photos et vidéos restent enregistrées dans le Drive.',
    'en':
        'The conversation of warranty claim {vin} is deleted for everyone, the workshop included. Photos and videos stay saved in the Drive.'
  },
  't_borrarTallerTxt': {
    'es':
        'Se borra tu conversación con {taller}, también del lado del taller. Los archivos siguen guardados en el Drive.',
    'it':
        'La tua conversazione con {taller} viene eliminata, anche dal lato dell’officina. I file restano salvati nel Drive.',
    'fr':
        'Votre conversation avec {taller} est supprimée, aussi du côté de l’atelier. Les fichiers restent enregistrés dans le Drive.',
    'en':
        'Your conversation with {taller} is deleted, on the workshop side too. Files stay saved in the Drive.'
  },
  't_borrarEquipoTxt': {
    'es':
        'Se borra esta conversación para todos los técnicos. Los archivos siguen guardados en el Drive.',
    'it':
        'Questa conversazione viene eliminata per tutti i tecnici. I file restano salvati nel Drive.',
    'fr':
        'Cette conversation est supprimée pour tous les techniciens. Les fichiers restent enregistrés dans le Drive.',
    'en': 'This conversation is deleted for all technicians. Files stay saved in the Drive.'
  },
  't_borrada': {
    'es': 'Conversación eliminada.',
    'it': 'Conversazione eliminata.',
    'fr': 'Conversation supprimée.',
    'en': 'Conversation deleted.'
  },
  't_escribile': {
    'es': 'Escribile un mensaje privado',
    'it': 'Scrivigli un messaggio privato',
    'fr': 'Envoyez-lui un message privé',
    'en': 'Send a private message'
  },
  't_sinChat': {
    'es':
        'Este taller todavía no tiene la versión de NervaDesk con chat y no va a ver los mensajes. Igual podés conectarte.',
    'it':
        'Questa officina non ha ancora la versione di NervaDesk con la chat e non vedrà i messaggi. Puoi comunque collegarti.',
    'fr':
        'Cet atelier n\'a pas encore la version de NervaDesk avec la discussion et ne verra pas les messages. Vous pouvez quand même vous connecter.',
    'en':
        'This workshop does not have the NervaDesk version with chat yet and will not see the messages. You can still connect.'
  },
  't_vacio': {
    'es': 'Todavía no hay mensajes.',
    'it': 'Ancora nessun messaggio.',
    'fr': 'Pas encore de messages.',
    'en': 'No messages yet.'
  },
  't_escribir': {
    'es': 'Escribí un mensaje',
    'it': 'Scrivi un messaggio',
    'fr': 'Écrivez un message',
    'en': 'Type a message'
  },
  't_mensajeDe': {
    'es': 'Mensaje de ',
    'it': 'Messaggio da ',
    'fr': 'Message de ',
    'en': 'Message from '
  },
  // ---- actualizaciones (nerva_update.dart) ----
  'u_hay': {
    'es': 'Hay una versión nueva de NervaDesk',
    'it': 'È disponibile una nuova versione di NervaDesk',
    'fr': 'Une nouvelle version de NervaDesk est disponible',
    'en': 'A new version of NervaDesk is available'
  },
  'u_actualizar': {
    'es': 'Actualizar',
    'it': 'Aggiorna',
    'fr': 'Mettre à jour',
    'en': 'Update'
  },
  'u_descargando': {
    'es': 'Descargando… {n}%',
    'it': 'Download in corso… {n}%',
    'fr': 'Téléchargement… {n} %',
    'en': 'Downloading… {n}%'
  },
  'u_instalando': {
    'es': 'Instalando. Si Windows pide permiso, toque «Sí»: NervaDesk se cierra y vuelve a abrirse solo.',
    'it': 'Installazione in corso. Se Windows chiede l’autorizzazione, scelga «Sì»: NervaDesk si chiude e si riapre da solo.',
    'fr': 'Installation en cours. Si Windows demande l’autorisation, cliquez sur « Oui » : NervaDesk se ferme puis se rouvre tout seul.',
    'en': 'Installing. If Windows asks for permission, click “Yes”: NervaDesk will close and reopen by itself.'
  },
  'u_reiniciando': {
    'es': 'NervaDesk se cierra y vuelve a abrirse con la versión nueva.',
    'it': 'NervaDesk si chiude e si riapre con la nuova versione.',
    'fr': 'NervaDesk se ferme et se rouvre avec la nouvelle version.',
    'en': 'NervaDesk will close and reopen with the new version.'
  },
  'u_reabrir': {
    'es': 'Listo. Cierre y vuelva a abrir NervaDesk.',
    'it': 'Fatto. Chiuda e riapra NervaDesk.',
    'fr': 'Terminé. Fermez puis rouvrez NervaDesk.',
    'en': 'Done. Close and reopen NervaDesk.'
  },
  'u_error': {
    'es': 'No se pudo actualizar. Intente de nuevo más tarde.',
    'it': 'Aggiornamento non riuscito. Riprovi più tardi.',
    'fr': 'La mise à jour a échoué. Réessayez plus tard.',
    'en': 'The update failed. Please try again later.'
  },
  'u_cancelado': {
    'es': 'Se canceló la instalación. Toque «Actualizar» para intentarlo de nuevo.',
    'it': 'Installazione annullata. Prema «Aggiorna» per riprovare.',
    'fr': 'Installation annulée. Cliquez sur « Mettre à jour » pour réessayer.',
    'en': 'The installation was cancelled. Click “Update” to try again.'
  },
  'u_version': {
    'es': 'Versión {n}',
    'it': 'Versione {n}',
    'fr': 'Version {n}',
    'en': 'Version {n}'
  },
  // ---- taller: chat en el celular (QR) ----
  'm_movil': {
    'es': 'Chat en el celular',
    'it': 'Chat sul telefono',
    'fr': 'Chat sur le téléphone',
    'en': 'Chat on your phone'
  },
  'm_ayuda': {
    'es':
        'Escanee este código con la cámara del celular. Se abre el chat con el soporte Nerva, donde puede mandar fotos y videos. Para tenerlo como una app, en el navegador del celular elija «Agregar a pantalla de inicio».',
    'it':
        'Inquadri questo codice con la fotocamera del telefono. Si apre la chat con l’assistenza Nerva, dove può inviare foto e video. Per averla come app, nel browser del telefono scelga «Aggiungi a schermata Home».',
    'fr':
        'Scannez ce code avec l’appareil photo du téléphone. La discussion avec le support Nerva s’ouvre : vous pouvez y envoyer des photos et des vidéos. Pour l’avoir comme une application, dans le navigateur du téléphone choisissez « Ajouter à l’écran d’accueil ».',
    'en':
        'Scan this code with the phone camera. It opens the chat with Nerva support, where you can send photos and videos. To keep it as an app, choose “Add to Home screen” in the phone browser.'
  },
  'm_vence': {
    'es': 'Sirve una sola vez y vence en 10 minutos',
    'it': 'Vale una sola volta e scade tra 10 minuti',
    'fr': 'Valable une seule fois, expire dans 10 minutes',
    'en': 'Single use, expires in 10 minutes'
  },
  'm_manual': {
    'es': 'Sin cámara: abra {url} en el celular y escriba el código.',
    'it': 'Senza fotocamera: apra {url} sul telefono e scriva il codice.',
    'fr':
        'Sans appareil photo : ouvrez {url} sur le téléphone et saisissez le code.',
    'en': 'No camera: open {url} on the phone and type the code.'
  },
  'm_vinculados': {
    'es': 'Celulares vinculados',
    'it': 'Telefoni collegati',
    'fr': 'Téléphones associés',
    'en': 'Linked phones'
  },
  'm_ninguno': {
    'es': 'Ninguno todavía.',
    'it': 'Nessuno per ora.',
    'fr': 'Aucun pour l’instant.',
    'en': 'None yet.'
  },
  'm_usado': {'es': 'Usado', 'it': 'Usato', 'fr': 'Utilisé', 'en': 'Used'},
  'm_quitar': {
    'es': 'Quitar',
    'it': 'Rimuovi',
    'fr': 'Retirer',
    'en': 'Remove'
  },
  'm_nuevo': {
    'es': 'Código nuevo',
    'it': 'Nuovo codice',
    'fr': 'Nouveau code',
    'en': 'New code'
  },
  'm_error': {
    'es':
        'No se pudo generar el código. Revise la conexión a internet y pruebe de nuevo en un minuto.',
    'it':
        'Impossibile generare il codice. Controlli la connessione a internet e riprovi tra un minuto.',
    'fr':
        'Impossible de générer le code. Vérifiez la connexion Internet et réessayez dans une minute.',
    'en':
        'Could not create the code. Check the internet connection and try again in a minute.'
  },
  // ---- taller: el QR en la ventana del chat ----
  'm_panel': {
    'es': 'Chat en el celular: escanee este código con la cámara.',
    'it': 'Chat sul telefono: inquadri questo codice con la fotocamera.',
    'fr': 'Discussion sur le téléphone : scannez ce code avec l’appareil photo.',
    'en': 'Chat on your phone: scan this code with the camera.'
  },
  'm_vencido': {
    'es': 'El código venció.',
    'it': 'Il codice è scaduto.',
    'fr': 'Le code a expiré.',
    'en': 'The code has expired.'
  },
  'm_listo': {
    'es': 'Celular vinculado ✓',
    'it': 'Telefono collegato ✓',
    'fr': 'Téléphone associé ✓',
    'en': 'Phone linked ✓'
  },
  // ---- taller: garantías (una por VIN; lo que se sube queda en la carpeta de ese VIN) ----
  'g_titulo': {
    'es': 'Garantías',
    'it': 'Garanzie',
    'fr': 'Garanties',
    'en': 'Warranty'
  },
  'g_una': {
    'es': 'Garantía',
    'it': 'Garanzia',
    'fr': 'Garantie',
    'en': 'Warranty claim'
  },
  'g_nueva': {
    'es': 'Nueva garantía',
    'it': 'Nuova garanzia',
    'fr': 'Nouvelle garantie',
    'en': 'New warranty claim'
  },
  'g_ayuda': {
    'es':
        'Escriba el VIN del vehículo (17 letras y números). Se crea una carpeta con ese número, donde quedan las fotos y los videos que suba.',
    'it':
        'Scriva il VIN del veicolo (17 lettere e numeri). Si crea una cartella con quel numero, dove restano le foto e i video che carica.',
    'fr':
        'Saisissez le VIN du véhicule (17 lettres et chiffres). Un dossier à ce numéro est créé : les photos et vidéos que vous envoyez y sont enregistrées.',
    'en':
        'Type the VIN of the vehicle (17 letters and numbers). A folder with that number is created to keep the photos and videos you upload.'
  },
  'g_vinMalo': {
    'es': 'El VIN tiene que tener 17 letras y números.',
    'it': 'Il VIN deve avere 17 lettere e numeri.',
    'fr': 'Le VIN doit comporter 17 lettres et chiffres.',
    'en': 'The VIN must have 17 letters and numbers.'
  },
  'g_tecnico': {
    'es': 'Técnico',
    'it': 'Tecnico',
    'fr': 'Technicien',
    'en': 'Technician'
  },
  'g_abrir': {
    'es': 'Abrir garantía',
    'it': 'Apri garanzia',
    'fr': 'Ouvrir la garantie',
    'en': 'Open warranty claim'
  },
  'g_ninguna': {
    'es':
        'Abra una garantía con el VIN del vehículo: las fotos y los videos quedan guardados en su carpeta.',
    'it':
        'Apra una garanzia con il VIN del veicolo: le foto e i video restano salvati nella sua cartella.',
    'fr':
        'Ouvrez une garantie avec le VIN du véhicule : les photos et vidéos sont enregistrées dans son dossier.',
    'en':
        'Open a warranty claim with the vehicle VIN: photos and videos are saved in its folder.'
  },
  'g_vacia': {
    'es':
        'Suba las fotos y los videos de esta garantía con el clip o arrastrándolos acá. Quedan guardados en la carpeta del VIN.',
    'it':
        'Carichi le foto e i video di questa garanzia con la graffetta o trascinandoli qui. Restano salvati nella cartella del VIN.',
    'fr':
        'Envoyez les photos et vidéos de cette garantie avec le trombone ou en les glissant ici. Elles sont enregistrées dans le dossier du VIN.',
    'en':
        'Upload the photos and videos for this warranty claim with the paper clip or by dragging them here. They are saved in the VIN folder.'
  },
  'g_requisitos': {
    'es':
        'Para tramitar la garantía envíe:\n• Descripción de la incidencia\n• Kilómetros de la moto\n• Fotos o videos del problema',
    'it':
        'Per gestire la garanzia invii:\n• Descrizione del problema\n• Chilometri della moto\n• Foto o video del problema',
    'fr':
        'Pour traiter la garantie, envoyez :\n• Description de l’incident\n• Kilométrage de la moto\n• Photos ou vidéos du problème',
    'en':
        'To process the warranty claim, send:\n• Description of the issue\n• Motorcycle mileage (km)\n• Photos or videos of the problem'
  },
  'e_version': {
    'es': 'Versión {v}',
    'it': 'Versione {v}',
    'fr': 'Version {v}',
    'en': 'Version {v}'
  },
  'e_desactualizada': {
    'es': 'sin actualizar',
    'it': 'da aggiornare',
    'fr': 'à mettre à jour',
    'en': 'needs update'
  },
  'g_error': {
    'es': 'No se pudo abrir la garantía. Pruebe de nuevo.',
    'it': 'Impossibile aprire la garanzia. Riprovi.',
    'fr': 'Impossible d’ouvrir la garantie. Réessayez.',
    'en': 'Could not open the warranty claim. Try again.'
  },
  // ---- técnico: garantías y su celular (QR de /equipo/, sin escribir la clave) ----
  't_garantias': {
    'es': 'Garantías',
    'it': 'Garanzie',
    'fr': 'Garanties',
    'en': 'Warranty'
  },
  't_garantia': {
    'es': 'Garantía',
    'it': 'Garanzia',
    'fr': 'Garantie',
    'en': 'Warranty claim'
  },
  'tc_ayuda': {
    'es':
        'Escaneá este código con la cámara de tu celular: se abre el chat del equipo con tu cuenta, sin escribir la clave. Para tenerlo como app, en el navegador elegí «Agregar a pantalla de inicio».',
    'it':
        'Inquadra questo codice con la fotocamera del telefono: si apre la chat del team con il tuo account, senza scrivere la chiave. Per averla come app, nel browser scegli «Aggiungi a schermata Home».',
    'fr':
        'Scannez ce code avec l’appareil photo du téléphone : la discussion de l’équipe s’ouvre avec votre compte, sans saisir la clé. Pour l’avoir comme une application, choisissez « Ajouter à l’écran d’accueil » dans le navigateur.',
    'en':
        'Scan this code with your phone camera: the team chat opens with your account, without typing the key. To keep it as an app, choose “Add to Home screen” in the browser.'
  },
  'tc_manual': {
    'es': 'Sin cámara: abrí {url} en el celular y entrá con tu clave.',
    'it': 'Senza fotocamera: apri {url} sul telefono ed entra con la tua chiave.',
    'fr':
        'Sans appareil photo : ouvrez {url} sur le téléphone et entrez avec votre clé.',
    'en': 'No camera: open {url} on the phone and sign in with your key.'
  },
  'tc_error': {
    'es':
        'No se pudo generar el código. Revisá la conexión y probá de nuevo en un minuto.',
    'it':
        'Impossibile generare il codice. Controlla la connessione e riprova tra un minuto.',
    'fr':
        'Impossible de générer le code. Vérifiez la connexion et réessayez dans une minute.',
    'en':
        'Could not create the code. Check the connection and try again in a minute.'
  },
  // ---- versión 16: autorización de equipos ----
  'p_titulo': {
    'es': 'Equipo pendiente de autorización',
    'it': 'Computer in attesa di autorizzazione',
    'fr': 'Ordinateur en attente d’autorisation',
    'en': 'Computer pending authorization'
  },
  'p_texto': {
    'es': 'Para usar la asistencia de Nerva, este equipo tiene que estar autorizado. Comuníquese con Nerva e indique este ID:',
    'it': 'Per usare l’assistenza Nerva, questo computer deve essere autorizzato. Contatti Nerva e indichi questo ID:',
    'fr': 'Pour utiliser l’assistance Nerva, cet ordinateur doit être autorisé. Contactez Nerva et indiquez cet ID :',
    'en': 'To use Nerva support, this computer must be authorized. Contact Nerva and give them this ID:'
  },
  'p_auto': {
    'es': 'Se habilita solo apenas lo autoricen.',
    'it': 'Si abilita da solo appena viene autorizzato.',
    'fr': 'Il s’active tout seul dès qu’il est autorisé.',
    'en': 'It turns on by itself as soon as it is authorized.'
  },
  'w_titulo': {
    'es': 'Asistencia remota Nerva',
    'it': 'Assistenza remota Nerva',
    'fr': 'Assistance à distance Nerva',
    'en': 'Nerva remote support'
  },
  'w_paso1': {
    'es': 'Elija un técnico en «{t}» y toque «{s}».',
    'it': 'Scelga un tecnico in «{t}» e tocchi «{s}».',
    'fr': 'Choisissez un technicien dans « {t} » et touchez « {s} ».',
    'en': 'Pick a technician in “{t}” and tap “{s}”.'
  },
  'w_paso2': {
    'es': 'Para escribirle o mandarle fotos, toque el globito al lado de su nombre.',
    'it': 'Per scrivergli o inviargli foto, tocchi il fumetto accanto al suo nome.',
    'fr': 'Pour lui écrire ou lui envoyer des photos, touchez la bulle à côté de son nom.',
    'en': 'To write to them or send photos, tap the bubble next to their name.'
  },
  'w_paso3': {
    'es': 'Para usar el chat desde el celular: menú ⋮ de «{t}» → «{m}».',
    'it': 'Per usare la chat dal telefono: menu ⋮ di «{t}» → «{m}».',
    'fr': 'Pour utiliser la discussion depuis le téléphone : menu ⋮ de « {t} » → « {m} ».',
    'en': 'To use the chat on your phone: ⋮ menu of “{t}” → “{m}”.'
  },
  's_soloTecnicos': {
    'es': 'Conectarse a otro equipo es solo para los técnicos de Nerva.',
    'it': 'Collegarsi a un altro computer è riservato ai tecnici Nerva.',
    'fr': 'Se connecter à un autre ordinateur est réservé aux techniciens Nerva.',
    'en': 'Connecting to another computer is only for Nerva technicians.'
  },
  't_autorizados': {
    'es': 'Autorizados',
    'it': 'Autorizzati',
    'fr': 'Autorisés',
    'en': 'Authorized'
  },
  't_llamar': {
    'es': 'Llamar',
    'it': 'Chiama',
    'fr': 'Appeler',
    'en': 'Call'
  },
  't_teLlama': {
    'es': 'te está llamando',
    'it': 'ti sta chiamando',
    'fr': 'vous appelle',
    'en': 'is calling you'
  },
  't_atender': {
    'es': 'Atender',
    'it': 'Rispondi',
    'fr': 'Répondre',
    'en': 'Answer'
  },
  't_abriendoLlamada': {
    'es': 'La llamada se abre en el navegador…',
    'it': 'La chiamata si apre nel browser…',
    'fr': "L'appel s'ouvre dans le navigateur…",
    'en': 'The call opens in the browser…'
  },
  't_sinNavegador': {
    'es': 'No se pudo abrir el navegador.',
    'it': 'Impossibile aprire il browser.',
    'fr': "Impossible d'ouvrir le navigateur.",
    'en': 'Could not open the browser.'
  },
  't_rechazar': {
    'es': 'Rechazar',
    'it': 'Rifiuta',
    'fr': 'Refuser',
    'en': 'Reject'
  },
  't_rechazados': {
    'es': 'Rechazados',
    'it': 'Rifiutati',
    'fr': 'Refusés',
    'en': 'Rejected'
  },
  't_quitarAut': {
    'es': 'Quitar',
    'it': 'Rimuovi',
    'fr': 'Retirer',
    'en': 'Remove'
  },
  't_confQuitar': {
    'es': '¿Quitarle la autorización a {n}? Deja de poder pedir asistencia y chatear al instante (vos te podés seguir conectando).',
    'it': 'Togliere l’autorizzazione a {n}? Non potrà più richiedere assistenza né chattare (tu puoi ancora collegarti).',
    'fr': 'Retirer l’autorisation à {n} ? Il ne pourra plus demander d’assistance ni discuter (vous pouvez toujours vous connecter).',
    'en': 'Remove the authorization from {n}? It can no longer request assistance or chat (you can still connect to it).'
  },
  't_pendientesN': {
    'es': 'Equipos pendientes de autorización: {n}',
    'it': 'Computer in attesa di autorizzazione: {n}',
    'fr': 'Ordinateurs en attente d’autorisation : {n}',
    'en': 'Computers pending authorization: {n}'
  },
  't_revisar': {
    'es': 'Revisar',
    'it': 'Vedi',
    'fr': 'Voir',
    'en': 'Review'
  },
  'e_registrados': {
    'es': 'Equipos registrados',
    'it': 'Dispositivi registrati',
    'fr': 'Appareils enregistrés',
    'en': 'Registered devices'
  },
  'e_alta': {
    'es': 'Dar de alta',
    'it': 'Registra',
    'fr': 'Enregistrer',
    'en': 'Register'
  },
  'e_altaTitulo': {
    'es': 'Dar de alta el equipo',
    'it': 'Registra il dispositivo',
    'fr': 'Enregistrer l’appareil',
    'en': 'Register the device'
  },
  'e_nombre': {
    'es': 'Nombre del taller',
    'it': 'Nome dell’officina',
    'fr': 'Nom de l’atelier',
    'en': 'Workshop name'
  },
  'servicio_activando': {
    'es': 'Activando el servicio de NervaDesk: Windows va a pedir permiso y la ventana se vuelve a abrir.',
    'it': 'Attivazione del servizio NervaDesk: Windows chiederà il permesso e la finestra si riaprirà.',
    'fr': 'Activation du service NervaDesk : Windows va demander l’autorisation et la fenêtre va se rouvrir.',
    'en': 'Turning on the NervaDesk service: Windows will ask for permission and the window will reopen.'
  },
  'captura_guardada': {
    'es': 'Captura guardada',
    'it': 'Screenshot salvato',
    'fr': 'Capture enregistrée',
    'en': 'Screenshot saved'
  },
  'rec_ayuda': {
    'es': 'Arrastrá para elegir la parte de la pantalla',
    'it': 'Trascina per scegliere la parte dello schermo',
    'fr': 'Faites glisser pour choisir la partie de l’écran',
    'en': 'Drag to choose the part of the screen'
  },
  'rec_toda': {
    'es': 'Toda la pantalla',
    'it': 'Tutto lo schermo',
    'fr': 'Tout l’écran',
    'en': 'Whole screen'
  },
  'rec_listo': {
    'es': 'Copiar y guardar',
    'it': 'Copia e salva',
    'fr': 'Copier et enregistrer',
    'en': 'Copy and save'
  },
  'img_pegada': {
    'es': 'Imagen pegada',
    'it': 'Immagine incollata',
    'fr': 'Image collée',
    'en': 'Pasted image'
  },
  'pegar_titulo': {
    'es': '¿Enviar esta imagen?',
    'it': 'Inviare questa immagine?',
    'fr': 'Envoyer cette image ?',
    'en': 'Send this image?'
  },
  'captura_ok': {
    'es': 'Captura guardada y copiada (Ctrl+V para pegarla)',
    'it': 'Screenshot salvato e copiato (Ctrl+V per incollarlo)',
    'fr': 'Capture enregistrée et copiée (Ctrl+V pour la coller)',
    'en': 'Screenshot saved and copied (Ctrl+V to paste it)'
  },
  'd_agendar': {
    'es': 'Agendar',
    'it': 'Aggiungi alla rubrica',
    'fr': 'Ajouter au carnet',
    'en': 'Add to address book'
  },
  'd_agendado': {
    'es': 'Agendado',
    'it': 'In rubrica',
    'fr': 'Dans le carnet',
    'en': 'In address book'
  },
  'd_quitar': {
    'es': 'Quitar del directorio',
    'it': 'Togli dalla rubrica',
    'fr': 'Retirer du carnet',
    'en': 'Remove from address book'
  },
  'd_vacio': {
    'es': 'Tu directorio está vacío. En la pestaña «{e}» tocá «Agendar» en los talleres con los que trabajás.',
    'it': 'La tua rubrica è vuota. Nella scheda «{e}» tocca «Aggiungi alla rubrica» sulle officine con cui lavori.',
    'fr': 'Votre carnet est vide. Dans l’onglet « {e} », touchez « Ajouter au carnet » sur les ateliers avec lesquels vous travaillez.',
    'en': 'Your address book is empty. In the “{e}” tab, tap “Add to address book” on the workshops you work with.'
  },
  'e_sinResultados': {
    'es': 'Nada coincide con «{q}».',
    'it': 'Nessun risultato per «{q}».',
    'fr': 'Aucun résultat pour « {q} ».',
    'en': 'Nothing matches “{q}”.'
  },
  'c_buscar': {
    'es': 'Buscar taller, ID o VIN',
    'it': 'Cerca officina, ID o VIN',
    'fr': 'Chercher atelier, ID ou VIN',
    'en': 'Search workshop, ID or VIN'
  },
  'c_sinMensajes': {
    'es': 'Sin mensajes',
    'it': 'Nessun messaggio',
    'fr': 'Aucun message',
    'en': 'No messages'
  },
  'g_todos': {
    'es': 'Técnicos de Nerva',
    'it': 'Tecnici Nerva',
    'fr': 'Techniciens Nerva',
    'en': 'Nerva technicians'
  },
  't_ayudaPend': {
    'es': 'Dalo de alta con el nombre del taller para que pueda pedir asistencia y chatear. Igual te podés conectar antes, para ayudar con la instalación.',
    'it': 'Registralo con il nome dell’officina perché possa richiedere assistenza e chattare. Puoi comunque collegarti prima, per aiutare con l’installazione.',
    'fr': 'Autorisez-le avec le nom de l’atelier pour qu’il puisse demander de l’assistance et discuter. Vous pouvez quand même vous connecter avant, pour aider à l’installation.',
    'en': 'Authorize it with the workshop name so it can request assistance and chat. You can still connect before that, to help with the installation.'
  },
};

/// La captura de la pantalla del otro equipo (tecla Impr Pant o el menú de la sesión): primero se elige la parte, al
/// estilo Lightshot (nerva_recorte.dart); esa parte se guarda en Descargas\NervaDesk capturas («Captura <taller o
/// equipo> (<ID>) AAAA-MM-DD HH.MM.SS.png») y queda copiada en el portapapeles. [manejar] le pasa la acción al
/// programa (devuelve "" si salió bien). Devuelve false si no se pudo ni empezar: entonces sale el cuadro de siempre
/// (Guardar como / Copiar / Cancelar), con la captura todavía guardada.
Future<bool> nervaGuardarCaptura(String peerId, String equipo,
    Future<String> Function(String accion) manejar) async {
  if (nervaRecorteAbierto) {
    await manejar('2'); // ya se está eligiendo otra: esta se descarta
    return true;
  }
  final sep = Platform.pathSeparator;
  final File tmp;
  try {
    final dt = Directory('${Directory.systemTemp.path}${sep}NervaDesk');
    await dt.create(recursive: true);
    tmp = File(
        '${dt.path}${sep}captura-${DateTime.now().microsecondsSinceEpoch}.png');
    // la captura entera a un archivo temporal ("0:<ruta>"); si falla, sigue guardada para el cuadro de siempre
    if ((await manejar('0:${tmp.path}')).isNotEmpty) return false;
  } catch (_) {
    return false;
  }
  try {
    final completa = await tmp.readAsBytes();
    Uint8List? png;
    try {
      png = await nervaRecortarCaptura(completa);
    } catch (_) {
      png = completa; // no se pudo mostrar para elegir: toda la pantalla, como antes
    }
    if (png == null) return true; // cancelada
    final base =
        await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}${sep}NervaDesk capturas');
    await dir.create(recursive: true);
    final ruta =
        '${dir.path}${sep}Captura ${_quienCaptura(peerId, equipo)} ${_sello()}.png';
    await File(ruta).writeAsBytes(png, flush: true);
    // copiarla ("6:<ruta>": no usa la captura guardada)
    final copiada = (await manejar('6:$ruta')).isEmpty;
    showToast('${nt(copiada ? 'captura_ok' : 'captura_guardada')}\n${dir.path}',
        timeout: const Duration(seconds: 5));
  } catch (_) {
    showToast(nt('g_error'));
  } finally {
    try {
      await tmp.delete();
    } catch (_) {}
  }
  return true;
}

String _quienCaptura(String peerId, String equipo) {
  final id = peerId.replaceAll(' ', '');
  final a = NervaDesk.i.agenda[id];
  var nombre = (a == null ? '' : (a['nombre'] ?? '').toString()).trim();
  if (nombre.isEmpty) nombre = equipo.trim();
  nombre = nombre
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (nombre.length > 60) nombre = nombre.substring(0, 60).trim();
  return nombre.isEmpty ? id : '$nombre ($id)';
}

String _sello() {
  final t = DateTime.now();
  String d(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${d(t.month)}-${d(t.day)} ${d(t.hour)}.${d(t.minute)}.${d(t.second)}';
}

/// Pegar en el chat: si en el portapapeles hay una imagen (una captura, una foto copiada), la guarda como PNG en la
/// carpeta temporal («Imagen pegada AAAA-MM-DD HH.MM.SS.png») y devuelve la ruta; si no hay, null.
Future<String?> nervaImagenPegada() async {
  try {
    final sep = Platform.pathSeparator;
    final dir = Directory('${Directory.systemTemp.path}${sep}NervaDesk');
    await dir.create(recursive: true);
    final ruta = '${dir.path}$sep${nt('img_pegada')} ${_sello()}.png';
    final r = await bind.sessionHandleScreenshot(
        sessionId: gFFI.sessionId, action: '5:$ruta');
    if (r == '1' && await File(ruta).exists()) return ruta;
  } catch (_) {}
  return null;
}

/// Aviso de Windows con sonido (el cartel de abajo a la derecha): se ve aunque NervaDesk esté minimizado, detrás de
/// otra ventana o con una sesión abierta. Si no se puede, al menos suena.
Future<void> nervaAvisoWindows(String titulo, String texto) async {
  try {
    final t = titulo.replaceAll('\n', ' ');
    final r = await bind.sessionHandleScreenshot(
        sessionId: gFFI.sessionId, action: '7:$t\n$texto');
    if (r.isEmpty) return;
  } catch (_) {}
  nervaSonido();
}

/// El sonido de aviso de Windows (con NervaDesk al frente no hace falta el cartel).
void nervaSonido() {
  try {
    SystemSound.play(SystemSoundType.alert);
  } catch (_) {}
}

/// ¿La ventana principal de NervaDesk es la que se está usando?
Future<bool> nervaVentanaAlFrente() async {
  try {
    return await windowManager.isFocused() && !await windowManager.isMinimized();
  } catch (_) {
    return false;
  }
}

/// Texto de la interfaz en el idioma de esta PC.
String nt(String clave) {
  final t = _textos[clave];
  if (t == null) return clave;
  return t[nervaIdioma()] ?? t['en'] ?? clave;
}

/// "Nombre · País" de un técnico, como lo ve el taller.
/// Conectarse a otro equipo es solo para los técnicos (los que tienen su clave cargada en esta PC).
/// Se lee de la configuración (no de NervaDesk.i): connect() también corre en las otras ventanas del programa.
bool nervaPuedeConectar() {
  try {
    return bind.mainGetLocalOption(key: kNervaOptTecnico).isNotEmpty;
  } catch (_) {
    return true;
  }
}

String nervaNombreTec(Map t) {
  final nombre = (t['nombre'] ?? t['usuario'] ?? '').toString();
  final pais = (t['pais'] ?? '').toString();
  return pais.isEmpty ? nombre : '$nombre · $pais';
}

/// Estado de un técnico (disponible | ocupado | fuera) en el idioma de esta PC.
String nervaEstadoTec(String e) => e == 'disponible'
    ? nt('eDisponible')
    : e == 'ocupado'
        ? nt('eOcupado')
        : nt('eFuera');

class NervaDesk {
  NervaDesk._();
  static final NervaDesk i = NervaDesk._();

  // Estado del soporte: cargando | disponible | ocupado | fuera | sincentral | clavemala
  // (taller: el mejor de todos los técnicos; técnico: como lo ven a él)
  final estado = 'cargando'.obs;
  // Taller: cada técnico con su estado [{usuario, nombre, pais, estado}]; el taller elige a quién pedirle asistencia
  final tecnicosTaller = <Map<String, dynamic>>[].obs;
  // Pedido del taller a cada técnico: usuario -> '' | enviado | visto | conectando | atendido
  final pedidoDe = <String, String>{}.obs;
  final errorDe = <String, String>{}.obs;
  final enviandoA = ''.obs; // usuario al que se está enviando el pedido
  // Taller: si la central lo autorizó (null = todavía no se sabe). Sin autorizar no ve a los técnicos ni chatea.
  final autorizado = RxnBool();
  final miIdTexto = ''.obs; // su ID (para mostrarlo mientras espera la autorización)

  // Técnico
  final esTecnico = false.obs;
  final miEstado = 'disponible'.obs;
  // con cuántos equipos tiene una sesión abierta (según la central: por eso lo ven Ocupado aunque esté Disponible)
  final conexiones = 0.obs;
  final Map<String, int> _abiertas = {}; // id -> sesiones de control abiertas en esta ventana
  final Map<String, Timer> _vivas = {}; // id -> aviso de cada minuto a la central
  final pedidos = <Map<String, dynamic>>[].obs;
  final agenda = <String, Map<String, dynamic>>{}.obs;
  final vistos = <String, int>{}.obs;
  final rechazados = <String, Map<String, dynamic>>{}.obs;
  final equiposPendientes = 0.obs; // equipos que esperan autorización
  final versionesEquipos = <String, int>{}.obs; // id -> versión de NervaDesk que tiene (la anota la central)
  final versionEstable = 0.obs; // versión publicada para todos
  final directorio = <String>[].obs; // IDs que este técnico agendó (pestaña «Directorio»)
  final pendientes = 0.obs;
  // los demás técnicos con su estado [{usuario, nombre, pais, estado}] (tarjeta del técnico)
  final equipoTec = <Map<String, dynamic>>[].obs;

  final Map<String, int> _pedidoN = {};
  String _miId = '';
  bool _iniciado = false;
  bool _primeraCarga = true;
  Timer? _timerEstado;
  final Map<String, Timer> _timersPedido = {};
  final Set<int> _avisados = {};
  final Map<String, String> _idiomaPeer = {};

  String get claveTecnico {
    try {
      return bind.mainGetLocalOption(key: kNervaOptTecnico);
    } catch (_) {
      return '';
    }
  }

  // El cliente de RustDesk, cuando va por proxy, identifica cada pedido por su URL: dos pedidos
  // simultáneos a la misma URL se pisarían. Por eso van en fila por URL. Los plazos los pone él.
  final Map<String, Future<void>> _filas = {};

  Future<http.Response> _req(String metodo, String ruta,
      {Map<String, dynamic>? cuerpo,
      bool tecnico = false,
      String? clave,
      String? taller}) {
    final h = <String, String>{
      'Content-Type': 'application/json; charset=utf-8',
      'User-Agent': 'NervaDesk',
    };
    if (tecnico) {
      h['X-ND-Tecnico'] = clave ?? claveTecnico;
    } else {
      h['X-ND-Clave'] = kNervaClaveApp;
      if (taller != null) h['X-ND-Taller'] = taller;
    }
    final uri = Uri.parse('$kNervaCentral$ruta');
    final listo = Completer<http.Response>();
    final anterior = _filas[uri.toString()] ?? Future<void>.value();
    final esta = anterior.then((_) async {
      try {
        listo.complete(metodo == 'GET'
            ? await http.get(uri, headers: h)
            : await http.post(uri, headers: h, body: jsonEncode(cuerpo ?? {})));
      } catch (e, st) {
        listo.completeError(e, st);
      }
    });
    _filas[uri.toString()] = esta;
    esta.whenComplete(() {
      if (identical(_filas[uri.toString()], esta))
        _filas.remove(uri.toString());
    });
    return listo.future;
  }

  Map<String, dynamic> _json(http.Response r) {
    // r.body: el cliente de RustDesk arma la respuesta desde un String (bodyBytes podría ser latin1)
    final j = jsonDecode(r.body);
    return j is Map<String, dynamic> ? j : <String, dynamic>{};
  }

  Future<String> _id() async {
    if (_miId.isEmpty) {
      try {
        _miId = (await bind.mainGetMyId()).replaceAll(' ', '');
      } catch (_) {}
    }
    return _miId;
  }

  // Para el chat (nerva_chat.dart): mismos pedidos, misma fila y mismo proxy.
  // taller: token del chat de este equipo (cabecera X-ND-Taller).
  Future<http.Response> central(String metodo, String ruta,
          {Map<String, dynamic>? cuerpo, bool tecnico = false, String? taller}) =>
      _req(metodo, ruta, cuerpo: cuerpo, tecnico: tecnico, taller: taller);
  Map<String, dynamic> json(http.Response r) => _json(r);
  Future<String> miId() => _id();

  /// Arranca la consulta periódica (ventana principal).
  void iniciar() {
    if (_iniciado) return;
    _iniciado = true;
    esTecnico.value = claveTecnico.isNotEmpty;
    try {
      if (bind.mainGetLocalOption(key: kNervaOptEstado) == 'ocupado') {
        miEstado.value = 'ocupado';
      }
    } catch (_) {}
    _ciclo();
    _timerEstado = Timer.periodic(const Duration(seconds: 30), (_) => _ciclo());
    NervaLlamadas.i.iniciar(); // llamadas entre técnicos: revisa cada 3 s si lo están llamando
    Future.delayed(const Duration(seconds: 4), _revisarServicio);
  }

  /// El servicio de Windows es lo que deja conectarse al técnico: tiene que estar siempre activo. Si al abrir el
  /// programa instalado lo encuentra detenido o sin crear, hace lo mismo que «Iniciar servicio» (Windows pide
  /// permiso y la ventana se vuelve a abrir). Como mucho un intento cada 10 minutos, por si no se da el permiso.
  Future<void> _revisarServicio() async {
    try {
      if (!Platform.isWindows || !bind.mainIsInstalled() || bind.isOutgoingOnly()) return;
      final detenido = await mainGetBoolOption(kOptionStopService);
      final creado = bind.mainIsInstalledDaemon(prompt: false);
      if (!detenido && creado) return;
      final ahora = DateTime.now().millisecondsSinceEpoch;
      final antes = int.tryParse(bind.mainGetLocalOption(key: kNervaOptServicio)) ?? 0;
      if (ahora - antes < 10 * 60 * 1000) return;
      await bind.mainSetLocalOption(key: kNervaOptServicio, value: '$ahora');
      showToast(nt('servicio_activando'), timeout: const Duration(seconds: 8));
      await Future.delayed(const Duration(seconds: 2));
      await start_service(true);
    } catch (_) {}
  }

  void detener() {
    _timerEstado?.cancel();
    for (final t in _timersPedido.values) {
      t.cancel();
    }
    _timersPedido.clear();
    _iniciado = false;
  }

  Future<void> _ciclo() async {
    if (esTecnico.value) {
      await _latido();
    } else {
      await _consultarEstado();
    }
  }

  // ---------------- Taller ----------------

  Future<void> _consultarEstado() async {
    try {
      final id = await _id();
      if (id.isNotEmpty) miIdTexto.value = id;
      final r =
          await _req('GET', '/api/estado?id=${Uri.encodeQueryComponent(id)}');
      if (r.statusCode == 200) {
        final j = _json(r);
        estado.value = j['estado']?.toString() ?? 'fuera';
        autorizado.value = j['autorizado'] != false;
        ponerTecnicos(j['tecnicos']);
      } else {
        estado.value = 'sincentral';
      }
    } catch (_) {
      estado.value = 'sincentral';
    }
  }

  /// Lista de técnicos que ve el taller (la traen el estado y el chat).
  void ponerTecnicos(dynamic l) {
    if (l is! List) return;
    final ts = l.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    if (jsonEncode(ts) != jsonEncode(tecnicosTaller.toList())) {
      tecnicosTaller.assignAll(ts);
    }
  }

  String _nombreDe(String usuario) {
    final t = tecnicosTaller.firstWhereOrNull((t) => t['usuario'] == usuario);
    return t == null ? usuario : (t['nombre']?.toString() ?? usuario);
  }

  /// El taller pide asistencia a un técnico.
  Future<void> pedir(String tecnico) async {
    if (enviandoA.value.isNotEmpty) return;
    enviandoA.value = tecnico;
    errorDe.remove(tecnico);
    try {
      final id = await _id();
      final r = await _req('POST', '/api/pedido',
          cuerpo: {'id': id, 'tecnico': tecnico, 'idioma': nervaIdioma()});
      if (r.statusCode == 200) {
        final j = _json(r);
        final n = (j['n'] as num?)?.toInt();
        if (n != null) _pedidoN[tecnico] = n;
        pedidoDe[tecnico] = j['estado']?.toString() ?? 'enviado';
        _seguirPedido(tecnico);
      } else if (r.statusCode == 409) {
        errorDe[tecnico] = nt('fueraTec').replaceAll('{n}', _nombreDe(tecnico));
        unawaited(_consultarEstado());
      } else if (r.statusCode == 429) {
        errorDe[tecnico] = nt('limite');
      } else {
        errorDe[tecnico] = nt('errorEnvio');
      }
    } catch (_) {
      errorDe[tecnico] = nt('errorEnvio');
    } finally {
      enviandoA.value = '';
    }
  }

  void _seguirPedido(String tecnico) {
    _timersPedido[tecnico]?.cancel();
    final desde = DateTime.now();
    _timersPedido[tecnico] =
        Timer.periodic(const Duration(seconds: 10), (t) async {
      final n = _pedidoN[tecnico];
      if (n == null || DateTime.now().difference(desde).inMinutes > 90) {
        // sin novedades en hora y media: se puede volver a pedir
        t.cancel();
        pedidoDe.remove(tecnico);
        return;
      }
      try {
        final id = await _id();
        final r = await _req(
            'GET', '/api/pedido/$n?id=${Uri.encodeQueryComponent(id)}');
        if (r.statusCode == 404) {
          t.cancel();
          pedidoDe.remove(tecnico);
          return;
        }
        if (r.statusCode != 200) return;
        final e = _json(r)['estado']?.toString() ?? '';
        pedidoDe[tecnico] = e;
        if (e == 'atendido') {
          t.cancel();
          Timer(const Duration(minutes: 2), () {
            if (pedidoDe[tecnico] == 'atendido') pedidoDe.remove(tecnico);
          });
        }
      } catch (_) {}
    });
  }

  // ---------------- Técnico ----------------

  Future<void> _latido() async {
    try {
      final r = await _req('POST', '/api/tecnico/estado',
          cuerpo: {'estado': miEstado.value}, tecnico: true);
      if (r.statusCode == 401) {
        estado.value = 'clavemala';
        return;
      }
      if (r.statusCode != 200) {
        estado.value = 'sincentral';
        return;
      }
      final j = _json(r);
      estado.value = j['estado']?.toString() ?? 'fuera';
      final eq = j['equipo'];
      if (eq is List) {
        final l = eq.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        if (jsonEncode(l) != jsonEncode(equipoTec.toList())) equipoTec.assignAll(l);
      }
      final ep = j['equiposPendientes'];
      if (ep is num) equiposPendientes.value = ep.toInt();
      final cx = j['conectado'];
      conexiones.value = cx is num ? cx.toInt() : 0;
      await cargarPedidos();
    } catch (_) {
      estado.value = 'sincentral';
    }
  }

  Future<void> cargarPedidos() async {
    try {
      final r = await _req('GET', '/api/tecnico/pedidos', tecnico: true);
      if (r.statusCode != 200) return;
      final lista = ((_json(r)['pedidos'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      pedidos.assignAll(lista);
      final abiertos = lista
          .where((p) => p['estado'] == 'enviado' || p['estado'] == 'visto')
          .toList();
      pendientes.value = abiertos.length;
      for (final p in abiertos) {
        final n = (p['n'] as num?)?.toInt() ?? 0;
        if (_avisados.add(n) && !_primeraCarga && p['estado'] == 'enviado') {
          showToast('${p['taller']}: ${nt('solicitar').toLowerCase()}',
              timeout: const Duration(seconds: 20));
          // el aviso de Windows con sonido, aunque NervaDesk esté minimizado o con una sesión abierta
          unawaited(nervaAvisoWindows('${p['taller']}', nt('t_pideAsistencia')));
          if (miEstado.value == 'disponible') unawaited(_traerAlFrente());
        }
      }
      _primeraCarga = false;
    } catch (_) {}
  }

  /// La ventana principal al frente (también para una llamada que entra).
  Future<void> alFrente() => _traerAlFrente();

  Future<void> _traerAlFrente() async {
    try {
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      await windowManager.focus();
    } catch (_) {}
  }

  Future<bool> marcar(int n, String nuevo) async {
    try {
      final r = await _req('POST', '/api/tecnico/pedido/$n',
          cuerpo: {'estado': nuevo}, tecnico: true);
      if (r.statusCode == 200) {
        await cargarPedidos();
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Al abrir la lista de pedidos: los nuevos pasan a "visto" (el taller lo ve en su pantalla).
  Future<void> marcarVistos() async {
    final nuevos = pedidos.where((p) => p['estado'] == 'enviado').toList();
    for (final p in nuevos) {
      final n = (p['n'] as num?)?.toInt();
      if (n != null) await marcar(n, 'visto');
    }
  }

  Future<void> cargarAgenda() async {
    try {
      final r = await _req('GET', '/api/tecnico/agenda', tecnico: true);
      if (r.statusCode != 200) return;
      final j = _json(r);
      final a = (j['agenda'] as Map?) ?? {};
      agenda.assignAll(a.map((k, v) =>
          MapEntry(k.toString(), Map<String, dynamic>.from(v as Map))));
      final v = (j['vistos'] as Map?) ?? {};
      vistos.assignAll(
          v.map((k, t) => MapEntry(k.toString(), (t as num).toInt())));
      final rc = (j['rechazados'] as Map?) ?? {};
      rechazados.assignAll(rc.map((k, x) => MapEntry(
          k.toString(), x is Map ? Map<String, dynamic>.from(x) : <String, dynamic>{})));
      final vs = (j['versiones'] as Map?) ?? {};
      versionesEquipos.assignAll(vs.map(
          (k, x) => MapEntry(k.toString(), x is num ? x.toInt() : 0)));
      versionEstable.value = (j['estable'] as num?)?.toInt() ?? 0;
      final dir = j['directorio'];
      if (dir is List) {
        final l = dir.map((e) => e.toString()).toList();
        if (jsonEncode(l) != jsonEncode(directorio.toList())) directorio.assignAll(l);
      }
      // los pendientes (vistos en 30 días, sin autorizar ni rechazar), como los cuenta la central
      final limite = DateTime.now()
          .subtract(const Duration(days: 30))
          .millisecondsSinceEpoch;
      equiposPendientes.value = vistos.entries
          .where((e) =>
              !agenda.containsKey(e.key) &&
              !rechazados.containsKey(e.key) &&
              e.value > limite)
          .length;
    } catch (_) {}
  }

  /// Rechaza un equipo pendiente (deja de avisar y de figurar como pendiente) o, con deshacer, lo vuelve a pendiente.
  Future<bool> rechazar(String id, {bool deshacer = false}) async {
    try {
      final r = await _req('POST', '/api/tecnico/rechazar',
          cuerpo: {'id': id.replaceAll(' ', ''), 'deshacer': deshacer},
          tecnico: true);
      if (r.statusCode == 200) {
        await cargarAgenda();
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Agenda (= da de alta) o borra (con nombre vacío) un taller por su ID. pais null: conserva el que tenía;
  /// conIdioma false: conserva el idioma (el alta es solo con el nombre).
  Future<bool> agendar(String id, String nombre, String? pais, String? idioma,
      {bool conIdioma = true}) async {
    try {
      final r = await _req('POST', '/api/tecnico/agenda',
          cuerpo: {
            'id': id.replaceAll(' ', ''),
            'nombre': nombre,
            if (pais != null) 'pais': pais,
            if (conIdioma) 'idioma': idioma
          },
          tecnico: true);
      if (r.statusCode == 200) {
        await cargarAgenda();
        await cargarPedidos();
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Agendar un equipo en el directorio de este técnico (o quitarlo). No cambia su autorización.
  Future<bool> cambiarDirectorio(String id, {bool quitar = false}) async {
    try {
      final r = await _req('POST', '/api/tecnico/directorio',
          cuerpo: {'id': id.replaceAll(' ', ''), 'quitar': quitar},
          tecnico: true);
      if (r.statusCode == 200) {
        final l = ((_json(r)['directorio'] as List?) ?? [])
            .map((e) => e.toString())
            .toList();
        directorio.assignAll(l);
        return true;
      }
    } catch (_) {}
    showToast(nt('t_noGuardo'));
    return false;
  }

  /// Verifica la clave contra la central y, si anda, la guarda. Devuelve el error o null.
  Future<String?> activarTecnico(String clave) async {
    clave = clave.trim();
    if (clave.isEmpty) return nt('t_faltaClave');
    try {
      final r = await _req('GET', '/api/tecnico/pedidos',
          tecnico: true, clave: clave);
      if (r.statusCode == 401) return nt('t_claveIncorrecta');
      if (r.statusCode != 200) {
        return nt('t_centralError').replaceAll('{n}', '${r.statusCode}');
      }
    } catch (_) {
      return nt('sincentral');
    }
    await bind.mainSetLocalOption(key: kNervaOptTecnico, value: clave);
    esTecnico.value = true;
    _primeraCarga = true;
    await _ciclo();
    return null;
  }

  Future<void> salirTecnico() async {
    try {
      await _req('POST', '/api/tecnico/estado',
          cuerpo: {'estado': 'fuera'}, tecnico: true);
    } catch (_) {}
    await bind.mainSetLocalOption(key: kNervaOptTecnico, value: '');
    esTecnico.value = false;
    pedidos.clear();
    agenda.clear();
    pendientes.value = 0;
    await _ciclo();
  }

  Future<void> cambiarEstado(String nuevo) async {
    miEstado.value = nuevo;
    await bind.mainSetLocalOption(key: kNervaOptEstado, value: nuevo);
    await _latido();
  }

  /// El técnico se conecta a un equipo: la central habilita la traducción y marca el pedido. Si es una sesión de
  /// control ([control]), mientras siga abierta los talleres lo ven Ocupado (si estaba Disponible): se avisa cada
  /// minuto que sigue abierta y al cerrarla, avisarFinSesion.
  Future<void> avisarSesion(String peerId, {bool control = false}) async {
    if (claveTecnico.isEmpty) return;
    final id = peerId.replaceAll(' ', '');
    if (control) {
      _abiertas[id] = (_abiertas[id] ?? 0) + 1;
      _vivas[id] ??= Timer.periodic(const Duration(seconds: 60), (_) async {
        try {
          await _req('POST', '/api/tecnico/sesion/viva',
              cuerpo: {'id': id}, tecnico: true);
        } catch (_) {}
      });
    }
    try {
      final r = await _req('POST', '/api/tecnico/sesion',
          cuerpo: {'id': id, if (control) 'vivo': 1}, tecnico: true);
      if (r.statusCode == 200) {
        final t = _json(r)['taller'];
        if (t is Map && t['idioma'] != null) {
          _idiomaPeer[id] = t['idioma'].toString();
        }
      }
    } catch (_) {}
  }

  /// El técnico cerró la sesión de control con un equipo: deja de figurar Ocupado por ella y, si llegó a ver la
  /// pantalla ([abierta]), la central da por atendido su pedido y el taller puede volver a pedir.
  Future<void> avisarFinSesion(String peerId, {bool abierta = true}) async {
    if (claveTecnico.isEmpty) return;
    final id = peerId.replaceAll(' ', '');
    final quedan = (_abiertas[id] ?? 1) - 1;
    if (quedan > 0) {
      _abiertas[id] = quedan; // otra sesión con el mismo equipo sigue abierta en esta ventana
      return;
    }
    _abiertas.remove(id);
    _vivas.remove(id)?.cancel();
    try {
      await _req('POST', '/api/tecnico/sesion/fin',
          cuerpo: {'id': id, 'abierta': abierta}, tecnico: true);
    } catch (_) {}
  }

  // ---------------- Traducción del chat ----------------

  static const Map<String, List<String>> _palabras = {
    'es': [
      'el',
      'los',
      'las',
      'que',
      'por',
      'para',
      'con',
      'está',
      'esta',
      'pero',
      'como',
      'ya',
      'muy',
      'hola',
      'gracias',
      'sí',
      'tengo',
      'puede',
      'cuando',
      'también',
      'hay',
      'qué',
      'cómo',
      'del',
      'se',
      'lo',
      'mi',
      'yo',
      'no'
    ],
    'it': [
      'il',
      'gli',
      'che',
      'per',
      'è',
      'ma',
      'come',
      'già',
      'molto',
      'ciao',
      'grazie',
      'non',
      'ho',
      'può',
      'della',
      'sono',
      'anche',
      'quando',
      'cosa',
      'perché',
      'di',
      'mi',
      'io',
      'questo',
      'ok'
    ],
    'fr': [
      'le',
      'les',
      'que',
      'pour',
      'avec',
      'est',
      'mais',
      'comme',
      'déjà',
      'très',
      'bonjour',
      'merci',
      'ne',
      'pas',
      'oui',
      'je',
      'vous',
      'aussi',
      'quand',
      'des',
      'du',
      'et',
      'ce',
      'il',
      'une'
    ],
    'en': [
      'the',
      'and',
      'is',
      'are',
      'for',
      'with',
      'but',
      'already',
      'very',
      'hello',
      'thanks',
      'not',
      'yes',
      'have',
      'can',
      'this',
      'that',
      'you',
      'also',
      'when',
      'what',
      'it',
      'to',
      'of',
      'please'
    ],
  };

  /// Idioma probable de un texto corto, solo si es bastante claro (para no gastar en traducir
  /// algo que ya está en el idioma de esta PC). Devuelve null si no está seguro.
  static String? idiomaProbable(String texto) {
    final palabras = texto
        .toLowerCase()
        .split(RegExp(r"[^a-záéíóúüñàèìòùâêîôûçëïœ]+"))
        .where((w) => w.isNotEmpty)
        .toList();
    final puntos = <String, int>{};
    for (final l in _palabras.keys) {
      puntos[l] = palabras.where((w) => _palabras[l]!.contains(w)).length;
    }
    final orden = puntos.entries.toList()..sort((a, b) => b.value - a.value);
    if (orden[0].value >= 2 && orden[0].value >= orden[1].value + 2) {
      return orden[0].key;
    }
    return null;
  }

  /// Traduce un mensaje recibido al idioma de esta PC. Devuelve null si no hace falta o si falla
  /// (en ese caso queda el original). soyControlador: esta PC es la del técnico.
  Future<String?> traducirRecibido(String texto,
      {required bool soyControlador, required String peerId}) async {
    final a = nervaIdioma();
    final t = texto.trim();
    if (t.isEmpty || t.length > 1000) return null;
    if (idiomaProbable(t) == a) return null;
    try {
      http.Response r;
      if (soyControlador) {
        if (claveTecnico.isEmpty) return null;
        final de = _idiomaPeer[peerId.replaceAll(' ', '')];
        if (de == a) return null;
        r = await _req('POST', '/api/tecnico/traducir',
            cuerpo: {'texto': t, 'a': a, if (de != null) 'de': de},
            tecnico: true);
      } else {
        r = await _req('POST', '/api/traducir',
            cuerpo: {'id': await _id(), 'texto': t, 'a': a});
      }
      if (r.statusCode != 200) return null;
      final s = _json(r)['texto']?.toString().trim() ?? '';
      if (s.isEmpty || s.toLowerCase() == t.toLowerCase()) return null;
      return s;
    } catch (_) {
      return null;
    }
  }
}
