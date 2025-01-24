#!/bin/bash

# linux_user_manager.sh
# Outil de gestion des utilisateurs pour RHEL
# License: GPL-3.0
#set -x

# Variables globales
. ./conf

# Fonctions de logging
log_message() {
    local message="$1"
    echo "$(date '+%Y-%m-%d %H:%M:%S') - $message" >> "$LOGFILE"
}

# Vérification des privilèges root
check_root() {
    if [ "$(id -u)" != "0" ]; then
        echo "Ce script doit être exécuté en tant que root"
        exit 1
    fi
}

# Fonction pour envoyer un email
send_email() {
    local to="$1"
    local subject="$2"
    local body="$3"

    # Utilisation de swaks pour l'envoi d'email (à installer: yum install swaks)
    swaks --from "$MAIL_FROM" \
          --to "$to" \
          --server "$SMTP_SERVER" \
          --port "$SMTP_PORT" \
          --auth-user "$SMTP_USER" \
          --auth-password "$SMTP_PASS" \
          --tls \
          --header "Subject: $subject" \
          --body "$body"

    if [ $? -eq 0 ]; then
        log_message "Email envoyé à $to"
        return 0
    else
        log_message "Échec de l'envoi d'email à $to"
        return 1
    fi
}

# Fonction pour créer un utilisateur
create_user() {
    local username="$1"
    local full_name="$2"
    local email="$3"
    local groups="$4"

    # Vérification si l'utilisateur existe déjà
    if id "$username" &>/dev/null; then
        echo "L'utilisateur $username existe déjà"
        return 1
    else

    # Création de l'utilisateur
    useradd -m -c "$full_name" "$username"

    # Ajout aux groupes si spécifiés
        if [ -n "$groups" ]; then
            usermod -aG "$groups" "$username"
        fi

    # Génération d'un mot de passe aléatoire
    local password=$(openssl rand -base64 12)
    echo "$username:$password" | chpasswd

    # Forcer le changement de mot de passe à la première connexion
    chage -d 0 "$username"

    # Stockage de l'email dans un attribut étendu de l'utilisateur
    usermod -c "$full_name|$email" "$username"

    # Préparation et envoi de l'email
    local mail_subject="Vos identifiants de connexion"
    local mail_body="Bonjour $full_name,

Voici vos identifiants de connexion :

Nom d'utilisateur : $username
Mot de passe temporaire : $password

Pour des raisons de sécurité, vous devrez changer ce mot de passe lors de votre première connexion.

Cordialement,
L'équipe système"

        if [ -n "$email" ]; then
            send_email "$email" "$mail_subject" "$mail_body"
        fi

    log_message "Utilisateur créé: $username ($full_name) <$email>"
    echo "Utilisateur $username créé avec succès"
    echo "Mot de passe temporaire: $password"
    [ -n "$email" ] && echo "Email envoyé à: $email"
    fi
}

# Fonction pour supprimer un utilisateur
delete_user() {
    local username="$1"
    local keep_home="$2"

    if ! id "$username" &>/dev/null; then
        echo "L'utilisateur $username n'existe pas"
        return 1
    else
        if [ "$keep_home" = "true" ]; then
            userdel "$username"
        else
            userdel -r "$username"
        fi

    log_message "Utilisateur supprimé: $username"
    echo "Utilisateur $username supprimé avec succès"
    fi
}

# Fonction pour modifier un utilisateur
modify_user() {
    local username="$1"
    local action="$2"
    local value="$3"

    if ! id "$username" &>/dev/null; then
        echo "L'utilisateur $username n'existe pas"
        return 1
    else

    case "$action" in
        "shell")
            usermod -s "$value" "$username"
            ;;
        "group-add")
            usermod -aG "$value" "$username"
            ;;
        "group-remove")
            gpasswd -d "$username" "$value"
            ;;
        "lock")
            usermod -L "$username"
            ;;
        "unlock")
            usermod -U "$username"
            ;;
        *)
            echo "Action non reconnue"
            return 1
            ;;
    esac

    log_message "Utilisateur modifié: $username ($action)"
    echo "Utilisateur $username modifié avec succès"
    fi
}

# Fonction pour lister les utilisateurs
list_users() {
    local filter="$1"

    echo "Liste des utilisateurs:"
    echo "----------------------"
    echo "USERNAME  UID  GID  FULL NAME  EMAIL  HOME  SHELL"

    if [ -n "$filter" ]; then
        getent passwd | grep "$filter" | awk -F: '{
            split($5, info, "|");
            fullname = info[1];
            email = info[2];
            if (email == "") email = "Non défini";
            print $1 "  " $3 "  " $4 "  " fullname "  " email "  " $6 "  " $7
        }'
    else
        getent passwd | awk -F: '$3 >= 1000 && $3 != 65534 {
            split($5, info, "|");
            fullname = info[1];
            email = info[2];
            if (email == "") email = "Non défini";
            print $1 "  " $3 "  " $4 "  " fullname "  " email "  " $6 "  " $7
        }'
    fi
}

# Fonction pour synchroniser les utilisateurs sur plusieurs machines
sync_users() {
    if [ ! -f "$HOSTS_FILE" ]; then
        echo "Fichier des hôtes non trouvé: $HOSTS_FILE"
        return 1
    fi

    if [ ! -f "$CONFIG_FILE" ]; then
        echo "Fichier de configuration non trouvé: $CONFIG_FILE"
        return 1
    fi

    # Création d'un fichier temporaire pour stocker les utilisateurs à synchroniser
    TEMP_PASSWD=$(mktemp)
    TEMP_SHADOW=$(mktemp)
    TEMP_GROUP=$(mktemp)

    # Lecture des utilisateurs à synchroniser depuis le fichier de configuration
    while IFS= read -r username || [ -n "$username" ]; do
        # Ignorer les lignes vides et les commentaires
        [[ -z "$username" || "$username" =~ ^# ]] && continue
        
        # Extraction des informations de l'utilisateur
        getent passwd "$username" >> "$TEMP_PASSWD"
        getent shadow "$username" >> "$TEMP_SHADOW"
        
        # Récupération des groupes de l'utilisateur
        groups=$(id -Gn "$username" 2>/dev/null)
        for group in $groups; do
            getent group "$group" >> "$TEMP_GROUP"
        done
    done < "$CONFIG_FILE"

    # Synchronisation avec chaque hôte
    while IFS= read -r host; do
        echo "Synchronisation avec $host..."

        # Vérification de la connexion SSH
        if ! ssh -q -o BatchMode=yes -o ConnectTimeout=5 "$host" echo ok &>/dev/null; then
            echo "Impossible de se connecter à $host"
            continue
        fi

        # Synchronisation des fichiers utilisateurs
        rsync -az "$TEMP_PASSWD" "$host":/etc/passwd.sync
        rsync -az "$TEMP_SHADOW" "$host":/etc/shadow.sync
        rsync -az "$TEMP_GROUP" "$host":/etc/group.sync

        # Traitement des groupes sur l'hôte distant
        ssh -t "$host" "bash -s" << EOF
            while IFS=':' read -r group_name group_passwd group_id group_list; do
                if grep -q "^${group_name}:" /etc/group; then
                    # Le groupe existe déjà, mise à jour des membres
                    existing_members=$(grep "^${group_name}:" /etc/group | cut -d: -f4)
                    new_members=${group_list}
                    if [ -n "$existing_members" ] && [ -n "$new_members" ]; then
                        final_members=$(echo "${existing_members},${new_members}" | tr ',' '\\n' | sort -u | tr '\\n' ',' | sed 's/,\$//')
                        sed -i "s/^${group_name}:.*\$/${group_name}:${group_passwd}:${group_id}:${final_members}/" /etc/group
                    fi
                else
                    # Nouveau groupe à créer
                    echo "${group_name}:${group_passwd}:${group_id}:${group_list}" >> /etc/group
                fi
            done < /etc/group.sync

            # Mise à jour des fichiers système
            cat /etc/passwd.sync >> /etc/passwd
            cat /etc/shadow.sync >> /etc/shadow
            pwconv
            grpconv
            rm -f /etc/passwd.sync /etc/shadow.sync /etc/group.sync
            sort -u -t: -k1,1 /etc/passwd -o /etc/passwd
            sort -u -t: -k1,1 /etc/shadow -o /etc/shadow
            sort -u -t: -k1,1 /etc/group -o /etc/group
EOF

        echo "Synchronisation terminée pour $host"
        log_message "Synchronisation effectuée avec $host"
    done < "$HOSTS_FILE"


    # Nettoyage des fichiers temporaires
    rm -f "$TEMP_PASSWD" "$TEMP_SHADOW" "$TEMP_GROUP"
}

# Fonction d'aide
show_help() {
    cat << EOF
Usage: $0 <commande> [options]

Commandes:
    create <username> <full_name> <email> [groups]   Créer un nouvel utilisateur
    delete <username> [--keep-home]          Supprimer un utilisateur
    modify <username> <action> <value>       Modifier un utilisateur
    list [filter]                           Lister les utilisateurs
    sync                                    Synchroniser les utilisateurs sur le parc
    help                                    Afficher cette aide

Actions de modification:
    shell       Changer le shell de l'utilisateur
    group-add   Ajouter l'utilisateur à un groupe
    group-remove Retirer l'utilisateur d'un groupe
    lock        Verrouiller le compte utilisateur
    unlock      Déverrouiller le compte utilisateur

Exemples:
    $0 create jdupont "Jean Dupont" "jean.dupont@example.com" "users,developers"
    $0 delete jdupont --keep-home
    $0 modify jdupont shell /bin/bash
    $0 list
    $0 sync
EOF
}

# Programme principal
main() {
    check_root

    case "$1" in
        "create")
            if [ "$#" -lt 4 ]; then
                echo "Usage: $0 create <username> <full_name> <email> [groups]"
                exit 1
            fi
            create_user "$2" "$3" "$4" "$5"
            ;;
        "delete")
            if [ "$#" -lt 2 ]; then
                echo "Usage: $0 delete <username> [--keep-home]"
                exit 1
            fi
            delete_user "$2" "${3:-false}"
            ;;
        "modify")
            if [ "$#" -lt 4 ]; then
                echo "Usage: $0 modify <username> <action> <value>"
                exit 1
            fi
            modify_user "$2" "$3" "$4"
            ;;
        "list")
            list_users "$2"
            ;;
        "sync")
            sync_users
            ;;
        "help"|*)
            show_help
            ;;
    esac
}

# Exécution du programme
main "$@"