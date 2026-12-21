// How the invitations table describes a link and the account behind it.
//
// Kept out of users.svelte so it can be tested, and out of helpers.js, which
// is shared code: a label only this app's invitations tab uses does not belong
// in a file other things depend on being the same.

// The server's state (AccessLinksController#index) and what it means to
// someone reading the table.
//
// "Used" and "Revoked" are both an empty digest; access_revoked_at is what
// tells them apart. A replaced link reads as the new one's state, since
// minting overwrites the digest and clears the revocation — the row always
// describes the latest link, and the per-link history is in the audit log.
const ACCESS_LINK_STATE = {
    outstanding: 'Waiting',
    expired: 'Ran out',
    revoked: 'Revoked',
    used: 'Used'
};

// An unknown state shows through rather than becoming blank: a row saying
// something odd is debuggable, and a row saying nothing is not.
function access_link_state_label(state){
    return ACCESS_LINK_STATE[state] || state || '';
}

// The account column answers the question the link column cannot: whether
// this person can sign in at all. An invited account is inactive until its
// link is claimed, and an account that is already active with a used link is
// somebody who was sent a recovery link and took it.
function access_link_rows(users){
    return (users || []).map( (u) => ({
        ...u,
        // The label is what the table shows; state_key is what code decides on.
        // Branching on the label would make renaming a column heading change
        // which buttons appear, and nothing would say so.
        state_key: u.state,
        state: access_link_state_label(u.state),
        account: u.activated ? 'Active' : 'Not yet active'
    }) );
}

export { ACCESS_LINK_STATE, access_link_state_label, access_link_rows };
