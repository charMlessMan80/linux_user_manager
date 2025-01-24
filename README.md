# linux_user_manager

Usage: ./linux_user_manager.bash <commande> [options]


Commandes:

    create <username> <full_name> <email> [groups]   Créer un nouvel utilisateur\n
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

    ./linux_user_manager.bash create jdupont "Jean Dupont" "jean.dupont@example.com" "users,developers"

    ./linux_user_manager.bash delete jdupont --keep-home

    ./linux_user_manager.bash modify jdupont shell /bin/bash

    ./linux_user_manager.bash list

    ./linux_user_manager.bash sync


